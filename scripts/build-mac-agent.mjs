import { execFileSync } from "node:child_process";
import { writeFileSync, readFileSync, mkdirSync, renameSync, unlinkSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { schema } from "../electron/db/schema.mjs";

export function buildAgent(output, arch = process.arch, testing = false) {
  const root = fileURLToPath(new URL("../", import.meta.url));
  mkdirSync(path.dirname(output), { recursive: true });
  const header = output + ".schema.h";
  const shortcuts = readFileSync(path.join(root,"electron/search/macos-settings.json"),"utf8");
  writeFileSync(header, "#define MNML_SCHEMA " + JSON.stringify(schema) + "\n" +
    "#define MNML_SHORTCUTS @" + JSON.stringify(JSON.stringify(JSON.parse(shortcuts))) + "\n");
  try {
    execFileSync("xcrun", ["clang", "-O2", "-fobjc-arc", "-fblocks", "-mmacosx-version-min=13.0",
      "-arch", arch === "arm64" ? "arm64" : "x86_64", "-include", header,
      ...(testing ? ["-DMNML_TEST"] : []),
      "-framework", "AppKit", "-framework", "Carbon", "-framework", "ServiceManagement",
      "-framework", "ImageIO", "-framework", "CoreGraphics", "-framework", "Security", "-lsqlite3",
      path.join(root, "electron/platform/agent.m"), path.join(root, "electron/platform/history.m"),
      "-o", output + ".tmp"], { stdio: "inherit" });
    renameSync(output + ".tmp", output);
  } finally { unlinkSync(header); }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  buildAgent(path.resolve("dist-electron/mnml-agent"));
}
