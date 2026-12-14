// Footprint is the cost macOS assigns to a process. RSS includes shared
// resident pages in each process. Keep the two metrics separate.
const { execFileSync } = require("node:child_process");
const path = require("node:path");

exports.createProbe = function createProbe(dir) {
  const probe = path.join(dir, "footprint");
  execFileSync("xcrun", ["clang", path.join(__dirname, "mac-footprint.c"), "-o", probe]);
  return processes => {
    const pids = processes.map(p => String(p.pid));
    const readings = new Map(execFileSync(probe, pids, { encoding: "utf8" })
      .trim().split("\n").map(row => {
        const [pid, cost, rss, ns] = row.split(" ").map(Number);
        return [pid, { cpu: ns / 1e9, cost: cost / 1048576, rss: rss / 1048576 }];
      }));
    const cost = p => readings.get(p.pid).cost;
    return {
      cpu: processes.reduce((n,p) => n + readings.get(p.pid).cpu, 0),
      kernelRss: processes.reduce((n,p) => n + readings.get(p.pid).rss, 0),
      cost: processes.reduce((n,p) => n + cost(p), 0),
      breakdown: processes.map(p => p.type + "=" + cost(p).toFixed(1)).join(" "),
    };
  };
};

// Only for the temporary test profile. Never request titles of copied URLs.
exports.blockLinkRequests = function blockLinkRequests() {
  require("node:http").request = require("node:https").request = () => { throw Error("offline test"); };
};
