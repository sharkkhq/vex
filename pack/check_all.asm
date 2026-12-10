// user/vex/pack/check_all.asm — Dual-Arch Contract & --no-simd Proof Gate for VEX Pack Library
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
import "user/vex/pack/ipc_proto.asm" as proto

org 0x100000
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

align 8
emit crc32c.rodata
emit deflate.rodata
emit codec.rodata
emit png.rodata
emit math.rodata
emit color.rodata
emit vector.rodata
emit vpk2.rodata
