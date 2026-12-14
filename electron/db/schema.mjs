// Also compiled into the standalone macOS monitor. Keep new-column indexes in migrate().
export const schema = `
    CREATE TABLE IF NOT EXISTS items (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      type TEXT NOT NULL CHECK(type IN ('text','image','link')),
      content_text TEXT,
      content_url TEXT,
      image_path TEXT,
      title TEXT,
      hostname TEXT,
      preview TEXT NOT NULL,
      hash TEXT NOT NULL UNIQUE,
      byte_size INTEGER DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      pinned_at INTEGER
    );

    CREATE INDEX IF NOT EXISTS idx_items_created_at ON items(created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_items_type ON items(type);

    CREATE VIRTUAL TABLE IF NOT EXISTS items_fts USING fts5(
      preview, content_text, title, hostname,
      content='items', content_rowid='id',
      tokenize='unicode61 remove_diacritics 2'
    );

    CREATE TRIGGER IF NOT EXISTS items_ai AFTER INSERT ON items BEGIN
      INSERT INTO items_fts(rowid, preview, content_text, title, hostname)
      VALUES (new.id, new.preview, new.content_text, new.title, new.hostname);
    END;

    CREATE TRIGGER IF NOT EXISTS items_ad AFTER DELETE ON items BEGIN
      INSERT INTO items_fts(items_fts, rowid, preview, content_text, title, hostname)
      VALUES ('delete', old.id, old.preview, old.content_text, old.title, old.hostname);
    END;

    CREATE TRIGGER IF NOT EXISTS items_au AFTER UPDATE OF preview, content_text, title, hostname ON items BEGIN
      INSERT INTO items_fts(items_fts, rowid, preview, content_text, title, hostname)
      VALUES ('delete', old.id, old.preview, old.content_text, old.title, old.hostname);
      INSERT INTO items_fts(rowid, preview, content_text, title, hostname)
      VALUES (new.id, new.preview, new.content_text, new.title, new.hostname);
    END;

    CREATE TABLE IF NOT EXISTS settings (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    );

    -- Saved snippets: user-curated reusable text. Independent of the
    -- clipboard history (which is volatile / capped). One row = one snippet.
    CREATE TABLE IF NOT EXISTS saved_snippets (
      id         INTEGER PRIMARY KEY AUTOINCREMENT,
      label      TEXT NOT NULL,           -- short display name shown in the list
      content    TEXT NOT NULL,           -- full text body that gets pasted
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_saved_updated_at ON saved_snippets(updated_at DESC);
  `;
