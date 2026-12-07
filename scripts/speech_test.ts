import { assert, assertEquals } from "jsr:@std/assert@1";

const path = (p: string) => new URL(`../${p}`, import.meta.url).pathname;

Deno.test("the Info.plist explains the speech recognition use", async () => {
  const plist = await Deno.readTextFile(path("Ding/Info.plist"));
  const text = plist.match(/<key>NSSpeechRecognitionUsageDescription<\/key>\s*<string>([^<]*)<\/string>/)?.[1] ?? "";
  assert(text.trim().length > 0, "no speech recognition usage description");
  assert(text.includes("Ding"));
});

Deno.test("the entitlements are the four the app had, with no network", async () => {
  const plist = await Deno.readTextFile(path("Ding/Ding.entitlements"));
  const keys = [...plist.matchAll(/<key>([^<]*)<\/key>/g)].map((m) => m[1]).sort();
  assertEquals(keys, [
    "com.apple.security.app-sandbox",
    "com.apple.security.application-groups",
    "com.apple.security.device.audio-input",
    "com.apple.security.personal-information.calendars",
  ]);
});

Deno.test("only Ding/Speech.swift imports Speech", async () => {
  const importers: string[] = [];
  for await (const entry of Deno.readDir(path("Ding"))) {
    if (!entry.isFile || !entry.name.endsWith(".swift")) continue;
    const source = await Deno.readTextFile(path(`Ding/${entry.name}`));
    if (/^\s*import Speech\b/m.test(source)) importers.push(entry.name);
  }
  assertEquals(importers, ["Speech.swift"]);
});
