// Child of mac-quick-look.cjs. Exit before the app under test starts so
// full-size source bitmaps and PNG encoders never enter its memory totals.
const { app, nativeImage } = require("electron");
const { createHash } = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");

function generate(dir, count) {
  const width = 2560, height = 1600;
  const pixels = Buffer.alloc(width * height * 4);
  const palette = [0xfffac689, 0xfffff1cb, 0xffd97052, 0xff29616b, 0xff123448];
  let noise = 1;
  for (let x = 0; x < width; x++) {
    const far = 710 + 96 * Math.sin(x / 230) - 63 * Math.cos(x / 150);
    const mid = 950 - 154 * Math.sin(x / 470);
    const near = 1260 + 170 * Math.sin(x / 440);
    for (let y = 0; y < height; y++) {
      const zone = y > near ? 4 : y > mid ? 3 : y > far ? 2 :
        (x - 1760) ** 2 + (y - 508) ** 2 < 236 ** 2 ? 1 : 0;
      noise = (Math.imul(noise, 1664525) + 1013904223) >>> 0;
      pixels.writeUInt32LE(palette[zone] - (noise >>> 28) * 0x010101, (y * width + x) * 4);
    }
  }
  const records = [];
  for (let i = 0; i < count; i++) {
    if (i) pixels.fill(0xff, (i - 1) * width * 128, i * width * 128);
    const png = nativeImage.createFromBitmap(pixels, { width, height }).toPNG();
    const hash = createHash("sha1").update(png).digest("hex");
    const file = path.join(dir, hash + ".png");
    fs.writeFileSync(file, png, { flag: "wx" });
    records.push({ hash, file, bytes: png.length });
  }
  return records;
}

const folder = process.argv[2];
if (app.isPackaged || !folder || !/^mnml-(look|agent)-/.test(path.basename(folder))) throw Error("Temporary profile required");
app.setPath("userData", folder);
const dir = path.join(folder, "images");
fs.mkdirSync(dir);
const count = Number(process.argv[3]);
if (![1, 5, 14].includes(count)) throw Error("Invalid fixture count");
fs.writeFileSync(path.join(folder, "fixtures.json"), JSON.stringify(generate(dir, count)), {flag:"wx"});
app.exit(0);
