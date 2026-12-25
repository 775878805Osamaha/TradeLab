import {readFileSync} from "node:fs";
import {snapshot} from "./structure.mjs";
const rows = JSON.parse(readFileSync(0, "utf8"));
const prefix = [];
for (const [time, open, high, low, close, volume] of rows) {
  prefix.push({time, open, high, low, close, volume, closed:true});
  console.log(JSON.stringify(snapshot(prefix)));
}
