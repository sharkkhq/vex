// user/vex/tests/vpk2_host_test.asm — Native Linux x86_64 Host Test Suite (`build/vpk2_host_test`)
// Build: .kyogre-pinned/kyogre build --target sysv_x64 -I . -o build/vpk2_host_test user/vex/tests/vpk2_host_test.asm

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
import "user/vex/tests/vpk2_test_core.asm" as tests

IN_CAP      = 16 * 1024 * 1024
OUT_CAP     = 16 * 1024 * 1024
OUT2_CAP    = 16 * 1024 * 1024
SCRATCH_CAP = 32 * 1024 * 1024
POOL_CAP    = 32 * 1024 * 1024

ehdr:
    emit elf.elf64_wx_header(entry=_start, base=ehdr, rx_size=text_end - ehdr, rw_off=text_end - ehdr, rw_vaddr=text_end, rw_filesz=0, rw_memsz=mem_end - text_end)

_start:
    and rsp, -16
    lea rdi, [rip + test_bufs]
    lea rax, [rip + in_buf]
    mov qword [rdi + tests.TestBuffers.in_buf], rax
    mov qword [rdi + tests.TestBuffers.in_cap], IN_CAP
    lea rax, [rip + out_buf]
    mov qword [rdi + tests.TestBuffers.out_buf], rax
    mov qword [rdi + tests.TestBuffers.out_cap], OUT_CAP
    lea rax, [rip + out2_buf]
    mov qword [rdi + tests.TestBuffers.out2_buf], rax
    mov qword [rdi + tests.TestBuffers.out2_cap], OUT2_CAP
    lea rax, [rip + scratch_buf]
    mov qword [rdi + tests.TestBuffers.scratch_buf], rax
    mov qword [rdi + tests.TestBuffers.scratch_cap], SCRATCH_CAP
    lea rax, [rip + pool_buf]
    mov qword [rdi + tests.TestBuffers.pool_buf], rax
    mov qword [rdi + tests.TestBuffers.pool_cap], POOL_CAP

    call tests.run_all_tests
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
emit tests.text

align 8
emit crc32c.rodata
emit deflate.rodata
emit codec.rodata
emit png.rodata
emit math.rodata
emit color.rodata
emit vector.rodata
emit vpk2.rodata
emit tests.rodata

align 4096
text_end:

// ============================================================================
// BSS (RW, nobits)
// ============================================================================

test_bufs   = text_end
in_buf      = test_bufs + 4096
out_buf     = in_buf + IN_CAP
out2_buf    = out_buf + OUT_CAP
scratch_buf = out2_buf + OUT2_CAP
pool_buf    = scratch_buf + SCRATCH_CAP
mem_end     = pool_buf + POOL_CAP
