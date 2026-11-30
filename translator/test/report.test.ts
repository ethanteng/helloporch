import assert from "node:assert/strict";
import { test } from "node:test";
import { parseJobConfig } from "../src/agent.ts";
import { counting, parseReport, sendReport, type Usage } from "../src/report.ts";

const report = { url: "https://porch.example/api/calls/translation/report", householdID: "house-1", callID: "call-1", stretch: "stretch-1", token: "signed" };
const job = { bedside: "mom", bedsideLanguage: "zh-Hant", bedsideVoice: "v1", familyLanguage: "en", familyVoice: "v2", by: "ethan" };

test("the job's report is kept when it's usable and left out when it isn't", () => {
  assert.deepEqual(parseJobConfig(JSON.stringify({ ...job, report })).report, report);
  assert.equal(parseJobConfig(JSON.stringify(job)).report, undefined);
  for (const bad of [null, "x", [], { ...report, url: "http://porch.example/r" }, { ...report, url: "not a url" }, { ...report, token: "" }, { ...report, callID: 7 }]) {
    assert.equal(parseReport(bad), undefined);
    // Translation still works without it.
    assert.equal(parseJobConfig(JSON.stringify({ ...job, report: bad })).bedside, "mom");
  }
});

test("each sentence sent to be translated is counted", async () => {
  const usage: Usage = { seconds: 0, sentences: 0, characters: 0 };
  const translate = counting(async function* () { yield "hello"; }, usage);
  for await (const _ of translate("你好", "bedside", "en", [])) { /* read it */ }
  translate("再見", "bedside", "en", []);
  assert.equal(usage.sentences, 2);
});

test("the report sends the counts and the stretch's proof, never its address", async () => {
  const sent: { url: string; body: unknown }[] = [];
  const ok = (async (url: string, init: RequestInit) => { assert.equal(init.redirect, "error"); sent.push({ url, body: JSON.parse(String(init.body)) }); return new Response(null, { status: 204 }); }) as typeof fetch;
  await sendReport(report, { seconds: 61.4, sentences: 12, characters: 840 }, ok);
  assert.deepEqual(sent, [{ url: report.url, body: { householdID: "house-1", callID: "call-1", stretch: "stretch-1", token: "signed", seconds: 61, sentences: 12, characters: 840 } }]);
  const refused = (async () => new Response(null, { status: 403 })) as typeof fetch;
  await assert.rejects(sendReport(report, { seconds: 1, sentences: 0, characters: 0 }, refused));
});
