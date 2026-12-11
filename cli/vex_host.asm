// user/vex/cli/vex_host.asm — Standalone Host CLI Executable (`build/vex-tool`)
// Zero libc, strict W^X ELF64 (Linux sysv_x64 / aapcs64) & Mach-O (macOS darwin_a64), reuses user/vex/vector.asm & user/vex/pack/vpk2.asm directly.
// Build: sapphire build --target <sysv_x64|aapcs64|darwin_a64> -I . -o build/vex-tool user/vex/cli/vex_host.asm

if_abi darwin_a64
    org 0x100000000
else
    org 0x400000
end

if_abi darwin_a64
    import "std/macho64_exe.asm" as mo_exe
    import "std/abi/darwin.asm" as dsys
else
    import "std/abi/elf64.asm" as elf
end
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
ARENA_HDR   = 0x4000
ARENA_SIZE  = ARENA_HDR + IN_CAP + OUT_CAP + SCRATCH_CAP + POOL_CAP
assert ARENA_SIZE <= 0xffffffff

if_abi darwin_a64
ehdr:
    emit mo_exe.hdr_minimal(entry=_start, base=ehdr, text_end=file_end, file_end=file_end, uuid0=0x74786576, uuid1=0x2d6c6f6f, uuid2=0x72616461, uuid3=0x34366177)
else
ehdr:
    emit elf.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=mem_end - text_end)
end

align 4
_start:
if_abi darwin_a64
    // macOS ARM64 LC_MAIN entry: x0 = argc, x1 = argv
    mov x19, x0
    mov x20, x1

    mov x0, 0
    movz x1, ARENA_SIZE & 0xffff
    movk x1, (ARENA_SIZE >> 16) & 0xffff, lsl 16
    mov x2, dsys.PROT_READ | dsys.PROT_WRITE
    mov x3, dsys.MAP_PRIV_ANON
    mov x4, -1
    mov x5, 0
    mov x16, dsys.SYS_MMAP
    svc 0x80
    b.cs .oom

    // Populate CliBuffers at base of zeroed mmap; data buffers start at +ARENA_HDR (16 KiB aligned)
    mov x2, x0
    add x3, x2, ARENA_HDR
    str x3, [x2, cli.CliBuffers.in_buf]
    mov x4, IN_CAP
    str x4, [x2, cli.CliBuffers.in_cap]
    add x3, x3, x4
    str x3, [x2, cli.CliBuffers.out_buf]
    mov x4, OUT_CAP
    str x4, [x2, cli.CliBuffers.out_cap]
    add x3, x3, x4
    str x3, [x2, cli.CliBuffers.scratch_buf]
    mov x4, SCRATCH_CAP
    str x4, [x2, cli.CliBuffers.scratch_cap]
    add x3, x3, x4
    str x3, [x2, cli.CliBuffers.pool_buf]
    mov x4, POOL_CAP
    str x4, [x2, cli.CliBuffers.pool_cap]

    mov x0, x19
    mov x1, x20
    bl cli.run_cli
    b io.exit_process

.oom:
    mov x0, 1
    b io.exit_process
elseif_arch aarch64
    // Linux AArch64 initial stack: [sp] = argc, [sp+8] = argv[0]
    ldr x0, [sp]
    add x1, sp, 8

    movz x2, cli_bufs & 0xffff
    movk x2, (cli_bufs >> 16) & 0xffff, lsl 16
    add x3, x2, 4096
    str x3, [x2, cli.CliBuffers.in_buf]
    mov x4, IN_CAP
    str x4, [x2, cli.CliBuffers.in_cap]
    add x3, x3, x4
    str x3, [x2, cli.CliBuffers.out_buf]
    mov x4, OUT_CAP
    str x4, [x2, cli.CliBuffers.out_cap]
    add x3, x3, x4
    str x3, [x2, cli.CliBuffers.scratch_buf]
    mov x4, SCRATCH_CAP
    str x4, [x2, cli.CliBuffers.scratch_cap]
    add x3, x3, x4
    str x3, [x2, cli.CliBuffers.pool_buf]
    mov x4, POOL_CAP
    str x4, [x2, cli.CliBuffers.pool_cap]

    bl cli.run_cli
    b io.exit_process
else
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
end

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

if_abi darwin_a64
    align 0x4000
file_end:
else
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
end
