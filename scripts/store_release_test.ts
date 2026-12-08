import { assert, assertEquals, assertFalse } from "jsr:@std/assert@1";
import { runStoreAction, type Store, type StorePart } from "./store_release.ts";
import type { AscVersion } from "./lib/asc.ts";

/** A fake store: reads answer from the fields, writes are recorded in `writes`. */
function fakeStore(opts: { differs?: Partial<Record<StorePart, boolean>>; unreadable?: StorePart; versions?: AscVersion[] } = {}) {
  const writes: string[] = [];
  const store: Store = {
    differs: (part) => opts.unreadable === part ? Promise.reject(new Error(`cannot read ${part}`)) : Promise.resolve(opts.differs?.[part] ?? false),
    locales: () => Promise.resolve(["en-US"]),
    versions: () => Promise.resolve(opts.versions ?? []),
    setVersion: (v) => { writes.push(`setVersion ${v}`); return Promise.resolve(); },
    setWhatsNew: (v, t) => { writes.push(`setWhatsNew ${v} ${t}`); return Promise.resolve(); },
    apply: (p, v) => { writes.push(`apply ${p} ${v}`); return Promise.resolve(); },
    submit: (v) => { writes.push(`submit ${v}`); return Promise.resolve(); },
    release: (id) => { writes.push(`release ${id}`); return Promise.resolve(); },
  };
  return { store, writes };
}

async function run(env: Record<string, string>, store: Store) {
  const lines: string[] = [];
  const code = await runStoreAction({ RELEASE_VERSION: "1.0.9", RELEASE_BUILD: "9", ...env }, store, (l) => lines.push(l));
  return { code, lines };
}

Deno.test("show prints one STORE_RESULT line with all five parts and writes nothing", async () => {
  const { store, writes } = fakeStore({ differs: { screenshots: true } });
  const { code, lines } = await run({ STORE_ACTION: "show", STORE_DRY: "1" }, store);
  assertEquals(code, 0);
  assertEquals(writes, []);
  assertEquals(lines.filter((l) => l.startsWith("STORE_RESULT")).length, 1);
  const last = lines[lines.length - 1];
  assert(last.startsWith("STORE_RESULT "));
  assertEquals(JSON.parse(last.slice("STORE_RESULT ".length)), {
    parts: {
      listing: { differs: false },
      screenshots: { differs: true },
      previews: { differs: false },
      subscriptions: { differs: false },
      settings: { differs: false },
    },
    locales: ["en-US"],
  });
});

Deno.test("show fails without the line when a part cannot be read", async () => {
  const { store, writes } = fakeStore({ unreadable: "settings" });
  const { code, lines } = await run({ STORE_ACTION: "show", STORE_DRY: "1" }, store);
  assert(code !== 0);
  assertFalse(lines.some((l) => l.startsWith("STORE_RESULT")));
  assertEquals(writes, []);
});

Deno.test("an unknown or missing action fails and changes nothing", async () => {
  for (const action of ["frobnicate", ""]) {
    const { store, writes } = fakeStore();
    const { code } = await run({ STORE_ACTION: action }, store);
    assert(code !== 0);
    assertEquals(writes, []);
  }
});

Deno.test("go_live releases an approved, held version and leaves a released one alone", async () => {
  const held = fakeStore({ versions: [{ id: "v2", versionString: "1.0.9", state: "PENDING_DEVELOPER_RELEASE" }, { id: "v1", versionString: "1.0.8", state: "READY_FOR_SALE" }] });
  assertEquals((await run({ STORE_ACTION: "go_live" }, held.store)).code, 0);
  assertEquals(held.writes, ["release v2"]);

  const live = fakeStore({ versions: [{ id: "v2", versionString: "1.0.9", state: "READY_FOR_SALE" }] });
  assertEquals((await run({ STORE_ACTION: "go_live" }, live.store)).code, 0);
  assertEquals(live.writes, []);

  const review = fakeStore({ versions: [{ id: "v2", versionString: "1.0.9", state: "IN_REVIEW" }] });
  assert((await run({ STORE_ACTION: "go_live" }, review.store)).code !== 0);
  assertEquals(review.writes, []);

  const missing = fakeStore({ versions: [] });
  assert((await run({ STORE_ACTION: "go_live" }, missing.store)).code !== 0);
});

Deno.test("each write action makes its one write; previews and subscriptions do nothing", async () => {
  const expected: Record<string, string[]> = {
    version: ["setVersion 1.0.9"],
    whats_new: ["setWhatsNew 1.0.9 Fixes"],
    listing: ["apply listing 1.0.9"],
    screenshots: ["apply screenshots 1.0.9"],
    settings: ["apply settings 1.0.9"],
    submit: ["submit 1.0.9"],
    previews: [],
    subscriptions: [],
  };
  for (const [action, writes] of Object.entries(expected)) {
    const fake = fakeStore();
    assertEquals((await run({ STORE_ACTION: action, RELEASE_WHATS_NEW: "Fixes" }, fake.store)).code, 0, action);
    assertEquals(fake.writes, writes, action);
  }
});

Deno.test("whats_new without text fails, and a rejected write returns non-zero", async () => {
  const blank = fakeStore();
  assert((await run({ STORE_ACTION: "whats_new", RELEASE_WHATS_NEW: "  " }, blank.store)).code !== 0);
  assertEquals(blank.writes, []);

  const { store } = fakeStore();
  store.submit = () => Promise.reject(new Error("boom"));
  assert((await run({ STORE_ACTION: "submit" }, store)).code !== 0);
});

Deno.test("a read-only run writes nothing", async () => {
  const fake = fakeStore();
  assertEquals((await run({ STORE_ACTION: "listing", STORE_DRY: "1" }, fake.store)).code, 0);
  assertEquals(fake.writes, []);
});
