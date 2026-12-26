import {readFileSync} from "node:fs";
import {observeClosed, snapshot} from "./structure.mjs";
const bars = JSON.parse(readFileSync(0, "utf8")).map(
  ([time, open, high, low, close, volume]) => ({time, open, high, low, close, volume, closed:true})
);
const audit = process.argv[2] === "--audit";
let seen = 0;
for (const state of observeClosed(bars)) {
  seen++;
  if (audit && JSON.stringify(state) !== JSON.stringify(snapshot(bars.slice(0, seen)))) {
    throw Error("Chan prefix disagrees at observation " + seen);
  }
  console.log(JSON.stringify(state));
}
