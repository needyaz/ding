import { assert, assertEquals, assertFalse, assertMatch } from "jsr:@std/assert@1";

const path = (p: string) => new URL(`../${p}`, import.meta.url).pathname;
const read = (p: string) => Deno.readTextFile(path(p));
const collapse = (s: string) => s.replace(/\s+/g, " ").trim();
const hex = async (bytes: Uint8Array<ArrayBuffer>) =>
  [...new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))].map((b) => b.toString(16).padStart(2, "0")).join("");

/** The block of a top-level target in project.yml (two-space indent under `targets:`). */
function target(yml: string, name: string): string {
  const lines = yml.split("\n");
  const start = lines.findIndex((l) => l === `  ${name}:`);
  assert(start >= 0, `target ${name} not found`);
  const out: string[] = [];
  for (const l of lines.slice(start + 1)) {
    if (/^ {0,2}\S/.test(l)) break;
    out.push(l);
  }
  return out.join("\n");
}

Deno.test("the pin names the Yogurt commit, both hashes and the local change", async () => {
  const lines = (await read("Vendor/yogurt/PIN")).replace(/\n$/, "").split("\n");
  assertEquals(lines.map((l) => l.split(": ")[0]), ["project", "commit", "file", "sha256", "upstream_sha256", "changes"]);
  const value = (i: number) => lines[i].slice(lines[i].indexOf(": ") + 2);
  assertMatch(value(1), /^[0-9a-f]{40}$/);
  assert(value(1).startsWith("8826a07"));
  assertEquals(value(4), "09bf133a171644ddd77b703a32e636f8fc9c5b330b4fab3bbfb11b6c221744df");
  assertMatch(value(3), /^[0-9a-f]{64}$/);
  const bytes = await Deno.readFile(path("Vendor/yogurt/yogurt-audio/main.swift"));
  assertEquals(value(3), await hex(bytes));
  assertMatch(value(5), /\S/);
  assertFalse(value(5) === "none");
});

Deno.test("the licence is Yogurt's MIT licence and ships unchanged", async () => {
  const licence = await read("Vendor/yogurt/LICENSE");
  const text = collapse(licence);
  assert(text.includes("MIT License"));
  assert(text.includes("Copyright (c) 2026 Frigade"));
  assert(text.includes("The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software."));
  const a = await Deno.readFile(path("Vendor/yogurt/LICENSE"));
  const b = await Deno.readFile(path("Ding/Resources/Licenses/yogurt-MIT.txt"));
  assertEquals(a, b);
});

Deno.test("project.yml builds the recorder and embeds it beside ding-mcp", async () => {
  const yml = await read("project.yml");
  const yogurt = target(yml, "yogurt-audio");
  assert(yogurt.includes("type: tool"));
  assert(/sources:\n\s+- Vendor\/yogurt\/yogurt-audio\/main\.swift/.test(yogurt));
  const audio = target(yml, "ding-recorder");
  assert(audio.includes("type: tool"));
  assert(/sources:\n\s+- Vendor\/yogurt\/yogurt-audio\/main\.swift/.test(audio));
  const ding = target(yml, "Ding");
  for (const name of ["ding-recorder", "ding-mcp"]) {
    assert(
      new RegExp(`- target: ${name}\\n\\s+embed: true\\n\\s+codeSign: true\\n\\s+copy:\\n\\s+destination: wrapper\\n\\s+subpath: Contents/Helpers`).test(ding),
      `${name} must be embedded in Contents/Helpers`,
    );
  }
  assert(/path: Ding\/Resources\/Licenses\n\s+type: folder/.test(ding));
});

Deno.test("the recorder's entitlements and usage texts stay private and in Ding's words", async () => {
  const ent = await read("DingAudioHelper/DingAudio.entitlements");
  for (const key of ["com.apple.security.app-sandbox", "com.apple.security.device.audio-input"]) {
    assert(new RegExp(`<key>${key}</key>\\s*<true/>`).test(ent), `${key} must be true`);
  }
  assert(ent.includes("com.apple.security.application-groups"));
  assertFalse(ent.includes("com.apple.security.network"));
  const info = await read("DingAudioHelper/Info.plist");
  for (const key of ["NSMicrophoneUsageDescription", "NSAudioCaptureUsageDescription"]) {
    const text = info.match(new RegExp(`<key>${key}</key>\\s*<string>([^<]*)</string>`))?.[1] ?? "";
    assert(text.length > 0, `${key} missing`);
    assert(text.includes("Ding"));
    assertFalse(text.includes("Yogurt"));
  }
  const app = await read("Ding/Ding.entitlements");
  assertEquals(
    [...app.matchAll(/<key>([^<]+)<\/key>/g)].map((m) => m[1]).sort(),
    [
      "com.apple.security.app-sandbox",
      "com.apple.security.application-groups",
      "com.apple.security.device.audio-input",
      "com.apple.security.personal-information.calendars",
    ],
  );
});

Deno.test("the embedded recorder inherits Ding's sandbox and has Ding's usage texts", async () => {
  const ent = await read("DingRecorderHelper/DingRecorder.entitlements");
  assertEquals(
    [...ent.matchAll(/<key>([^<]+)<\/key>/g)].map((m) => m[1]).sort(),
    ["com.apple.security.app-sandbox", "com.apple.security.inherit"],
  );
  assertEquals([...ent.matchAll(/<true\/>/g)].length, 2);
  for (const file of ["Ding/Info.plist", "DingRecorderHelper/Info.plist"]) {
    const info = await read(file);
    for (const key of ["NSMicrophoneUsageDescription", "NSAudioCaptureUsageDescription"]) {
      const text = info.match(new RegExp(`<key>${key}</key>\\s*<string>([^<]*)</string>`))?.[1] ?? "";
      assert(text.includes("Ding"), `${file}: ${key}`);
    }
  }
});
