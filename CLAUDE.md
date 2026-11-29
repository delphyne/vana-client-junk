# Working in this repo

- **Not written yet.** `handoffs/2026-11-29-junk.md` is the plan (two phases, the decisions made, the open
  questions). Read it first and keep it current as work lands.
- The repo root will be the mod folder (`mod.toml`, `init.lua`). `make install` links it into the client's mods
  folder (`~/.local/share/vana-client/mods/junk` on Linux, `~/Library/Application Support/vana-client/mods/junk` on
  macOS), so an edit is live after `/lua reload junk` in game; tell the user when one is needed.
- `make check` before handing over: Lua syntax and stray globals on every Lua file, `tools/check.py` on `mod.toml`
  (setting `values` / `options` lengths, at most 201 values in an `int` / `number` row, no command named `lua` or
  `mods`), then the tests. Until `mod.toml` and `init.lua` exist it says so and stops. The host's Lua may be 5.5; the
  client runs 5.4: avoid 5.5-only syntax.
- Keep logic that does not need the client in `lib/` (Lua's own names only; check-globals enforces it) with tests in
  `test/test_*.lua`; `init.lua` is the glue to the client's API, and `test/test_init.lua` runs it against stand-ins.
- The API is vana-client's: `../vana-client/docs/modding/reference/` (our fork, delphyne/vana-client; upstream
  lenonk/vana-client). The stock mods this one borrows from are `sell-hand-in` and `loot-rules` in
  `../vana-client/crates/vana-client/assets/mods/`.
- Selling cannot be undone and skips the price prompt: test with the `dry_run` setting on first.
- The sibling mods `../vana-client-pop` and `../vana-client-randommount` share this layout: keep the Makefile,
  `tools/` and `test/run.lua` in step.
- The client logs to `~/.local/share/vana-client/vana-client.log` (Lua errors included).
