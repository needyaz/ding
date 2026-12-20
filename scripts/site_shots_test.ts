import { assert, assertEquals } from "jsr:@std/assert@1";

const root = new URL("..", import.meta.url).pathname;

/** The pixel width of a WebP (lossy VP8, lossless VP8L or extended VP8X). */
function webpWidth(b: Uint8Array): number {
  const tag = (o: number) => String.fromCharCode(...b.slice(o, o + 4));
  assertEquals(tag(0), "RIFF");
  assertEquals(tag(8), "WEBP");
  const v = new DataView(b.buffer, b.byteOffset);
  switch (tag(12)) {
    case "VP8 ": return v.getUint16(26, true) & 0x3fff;
    case "VP8L": return (v.getUint16(21, true) & 0x3fff) + 1;
    case "VP8X": return (b[24] | (b[25] << 8) | (b[26] << 16)) + 1;
    default: throw new Error("unknown WebP chunk " + tag(12));
  }
}

Deno.test("site-shots makes one 1280px-wide WebP per committed PNG, and nothing else", async () => {
  const pngs = [...Deno.readDirSync(root + "listing/screenshots/en-US")].filter((e) => e.name.endsWith(".png")).map((e) => e.name.replace(/\.png$/, "")).sort();
  assert(pngs.length > 0);
  const out = root + "build/site/shots";
  const r = await new Deno.Command("make", { args: ["--no-print-directory", "-C", root, "site-shots"], stdout: "piped", stderr: "piped" }).output();
  assert(r.success, new TextDecoder().decode(r.stdout) + new TextDecoder().decode(r.stderr));
  const files = [...Deno.readDirSync(out)].map((e) => e.name).sort();
  assertEquals(files, pngs.map((n) => n + ".webp"));
  for (const f of files) assertEquals(webpWidth(await Deno.readFile(`${out}/${f}`)), 1280, f);
});
