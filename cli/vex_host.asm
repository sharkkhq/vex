// user/vex/cli/vex_host.asm — Standalone Linux x86_64 Host CLI Executable (`build/vex-tool`)
// Zero libc, strict W^X ELF64, reuses user/vex/vector.asm & user/vex/pack/vpk2.asm directly.
// Build: .kyogre-pinned/kyogre build --target sysv_x64 -I . -o build/vex-tool user/vex/cli/vex_host.asm

org 0x400000

import "std/abi/elf64.asm" as elf
import "std/hash/crc32c.asm" as crc32c
import "std/compress/deflate.asm" as deflate
import "std/toml.asm" as toml
import "std/enc/codec.asm" as codec
import "std/gfx/png.asm" as png
import "std/gfx/blit.asm" as blit
import "user/lib/gfx/math.asm" as math
import "user/lib/gfx/color.asm" as color
import "user/lib/gfx/blur_shadow.asm" as effects
import "user/vex/vector.asm" as vector
import "user/vex/pack/vpk2.asm" as vpk2
import "user/vex/cli/host_io.asm" as io
import "user/vex/cli/cli_core.asm" as cli

IN_CAP      = 32 * 1024 * 1024
OUT_CAP     = 32 * 1024 * 1024
SCRATCH_CAP = 32 * 1024 * 1024
POOL_CAP    = 64 * 1024 * 1024

ehdr:
    emit elf.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=mem_end - text_end)

_start:
    // Linux x86_64 initial stack: [rsp] = argc, [rsp+8] = argv[0], rsp is 16-byte aligned
    mov rdi, qword [rsp]
    lea rsi, [rsp + 8]
    and rsp, -16

    lea rdx, [rip + cli_bufs]
    lea rax, [rip + in_buf]
    mov qword [rdx + cli.CliBuffers.in_buf], rax
    mov qword [rdx + cli.CliBuffers.in_cap], IN_CAP
    lea rax, [rip + out_buf]
    mov qword [rdx + cli.CliBuffers.out_buf], rax
    mov qword [rdx + cli.CliBuffers.out_cap], OUT_CAP
    lea rax, [rip + scratch_buf]
    mov qword [rdx + cli.CliBuffers.scratch_buf], rax
    mov qword [rdx + cli.CliBuffers.scratch_cap], SCRATCH_CAP
    lea rax, [rip + pool_buf]
    mov qword [rdx + cli.CliBuffers.pool_buf], rax
    mov qword [rdx + cli.CliBuffers.pool_cap], POOL_CAP

    call cli.run_cli
    mov rdi, rax
    call io.exit_process

// ============================================================================
// Emitted Freestanding Code & Read-Only Data
// ============================================================================

emit crc32c.text
emit deflate.text
emit toml.text
emit codec.text
emit png.text
emit blit.text
emit math.text
emit color.text
emit effects.text
emit vector.text
emit vpk2.text
emit io.text
emit cli.text

align 8
emit crc32c.rodata
emit deflate.rodata
emit codec.rodata
emit png.rodata
emit math.rodata
emit color.rodata
emit vector.rodata
emit vpk2.rodata
emit cli.rodata

align 4096
text_end:

// ============================================================================
// BSS (RW, nobits — demand-paged lazily by Linux)
// ============================================================================

cli_bufs    = text_end
in_buf      = cli_bufs + 4096
out_buf     = in_buf + IN_CAP
scratch_buf = out_buf + OUT_CAP
pool_buf    = scratch_buf + SCRATCH_CAP
mem_end     = pool_buf + POOL_CAP
