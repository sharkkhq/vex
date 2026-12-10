# vex

**VEX** (Vector Exchange) — Native declarative & animated vector graphics engine (`vex 1`), pure dual-arch Kyogre assembly (`sysv_x64` + `aapcs64`, `--no-simd`, 100% PIC), VPK2 icon pack compiler & verifier, standalone CLI (`vex-tool` / `vex.exe`), and offline SVG → VEX converter.

Part of the **Ruby OS / Emerald Desktop** ecosystem (`https://github.com/sharkkhq/ruby`).

## Layout

- `vector.asm`, `vector_parse.asm`, `vector_rast.asm` — Authoritative VEX v1.1 parser, validator, animation timing (`hotspot`, `frame`, `loop`, `duration`, pure-integer `*_to` transforms), analytic signed-area linear-light rasterizer, and VPK2 reader.
- `pack/vpk2.hydro` (`pack/vpk2.asm`) — Freestanding dual-arch deterministic CRC32C-verified VPK2 icon pack compiler & verifier.
- `pack/ipc_proto.asm`, `pack/check_all.asm` — Confined RPC worker wire protocol (`HANDLE_VEX_CTL`, `VEX_MAGIC`) and dual-arch `--no-simd --contracts` proof gate.
- `cli/vex_host.asm`, `cli/vex_ruby.asm`, `cli/cli_core.hydro`, `cli/host_io.asm` — Native Linux `x86_64` host CLI (`build/vex-tool`) and Ruby OS confined worker (`/System/Commands/vex.exe`).
- `tests/vector_host_test.asm`, `tests/vpk2_host_test.asm`, `tests/vpk2_test_core.hydro` — Native host unit test suites & render CLI.
- `tools/svg_to_vex.py` — Offline SVG → VEX converter (including multi-frame animated cursor import) & Spec 13 validator.
- `tools/test_vex.py` — Full dual-arch contract, conformance, transactional-rollback & icon corpus test runner.

## Mounting in Ruby

Mounted as a git submodule at `user/vex` inside `sharkkhq/ruby` (see `docs/spec/13-vex-vector-format.md`).

## License

MIT
