import { assert, assertEquals, assertFalse } from "jsr:@std/assert@1";

const path = (p: string) => new URL(`../${p}`, import.meta.url).pathname;
const read = (p: string) => Deno.readTextFile(path(p));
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

Deno.test("the pin names the library and model and matches the copied files", async () => {
  const lines = (await read("Vendor/sherpa-onnx/PIN")).replace(/\n$/, "").split("\n");
  assertEquals(lines, [
    "library: sherpa-onnx v2.0.3 (Apache-2.0), with ONNX Runtime (MIT)",
    "library_source: https://github.com/k2-fsa/sherpa-onnx/releases/download/v2.0.3/sherpa-onnx-v2.0.3-osx-universal2-shared-no-tts.tar.bz2",
    "library_archive_sha256: 9fa9f41b28b961a32ff538ae640dd54f7e92c3c2942d1a41728f36153e747ce5",
    "sha256 Vendor/sherpa-onnx/lib/libsherpa-onnx-c-api.dylib: e7c765f82b8e1b6704f61692e937a8a8fb4eacd8b438febe808f94aba3c9c9ae",
    "sha256 Vendor/sherpa-onnx/lib/libonnxruntime.dylib: 0181c2458590a90540a64ec218a78c9a4879f55747349253e54fa97d0d8de7eb",
    "model: NVIDIA TitaNet Large (CC BY 4.0), converted to ONNX by the sherpa-onnx project",
    "model_source: https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/nemo_en_titanet_large.onnx",
    "sha256 Ding/Resources/Voices/titanet-large-en.onnx: d51abcf31717ef28162f26acb9d44dd4127c3d44c9b8624f699f3425daca8e77",
    "changes: none",
  ]);
  for (const line of lines.filter((l) => l.startsWith("sha256 "))) {
    const [, file, sum] = line.match(/^sha256 (.+): ([0-9a-f]{64})$/)!;
    assertEquals(await hex(await Deno.readFile(path(file))), sum, file);
  }
});

Deno.test("the model has its size and the licences ship", async () => {
  assertEquals((await Deno.stat(path("Ding/Resources/Voices/titanet-large-en.onnx"))).size, 101_405_493);
  for (const f of ["sherpa-onnx-Apache-2.0", "onnxruntime-MIT", "titanet-CC-BY-4.0"]) {
    assert((await Deno.stat(path(`Ding/Resources/Licenses/${f}.txt`))).size > 0, f);
  }
});

Deno.test("the app has no network entitlement and bundles the model and library", async () => {
  assertFalse((await read("Ding/Ding.entitlements")).includes("com.apple.security.network"));
  const ding = target(await read("project.yml"), "Ding");
  assert(ding.includes("- path: Ding/Resources/Voices\n        type: folder"));
  assert(ding.includes("- Resources/Voices"));
  for (const lib of ["libsherpa-onnx-c-api", "libonnxruntime"]) {
    assert(ding.includes(`- framework: Vendor/sherpa-onnx/lib/${lib}.dylib\n        embed: true\n        codeSign: true`), lib);
  }
});

Deno.test("the test recordings are unchanged and credited", async () => {
  const sums: Record<string, string> = {
    "1272-128104-0000": "4e25e22555cd16e90edb0a3b49fdcf1fe652b2a1250ab643634db33895c75b41",
    "1272-128104-0006": "12475ade3c01c9f750bfc95e1c5a5dd05afcfe30141a0f5464da59f0c01d26e4",
    "1272-128104-0008": "08a3f099d544fac5df1b6105bfd4952d911995f271b494c9a689c083c39ab855",
    "1272-128104-0010": "2ebbcaa44f14c15fd8afd0e4a71cae494377d30812a0ba05d6be07c55d00bbea",
    "1272-128104-0012": "222cd90cd9edf086096fb0abba901b772f8ca4e763d5becb803b0a7f9b16ace9",
    "1462-170138-0006": "ecaddfdff6449400a4d4e5131bfc3d32c51cf483c30f21893318c605675c391e",
    "1462-170138-0007": "70e86d916ad59bfaf35479e5a3a5b422b337b4247ae59ccbff0785fb43aff884",
    "1462-170138-0008": "41859b349bbe0ea5dd7bc5d2863aa7e9ea1b3ec87794479a96058ee7e4e65529",
  };
  for (const [name, sum] of Object.entries(sums)) {
    assertEquals(await hex(await Deno.readFile(path(`DingTests/Voices/${name}.flac`))), sum, name);
  }
  const credits = await read("DingTests/Voices/CREDITS.txt");
  assert(credits.includes("LibriSpeech") && credits.includes("CC BY 4.0"));
});
