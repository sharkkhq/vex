// user/vex/pack/ipc_proto.asm — Confined VEX Worker IPC Wire Protocol (0 bytes emitted on import)
// Dual-Arch (`sysv_x64` + `aapcs64`), little-endian, compile-time layout proofs.
//
// Handle Slot Convention for confined worker invocation:
//   Slot 0..2: Standard self handles (SelfProc, SelfVmSpace, SelfJob)
//   Slot 3:    HANDLE_VEX_CTL — OBJ_CHANNEL_END carrying VexRequest / VexReply + RO VmObj handles
//
// Security & Resource Contract:
//   - Callers should seal untrusted input VmObjs read-only (SYS_VMOBJ_SEAL_EXEC with
//     VMO_SEAL_FLAG_READ_ONLY) before transferring them, preventing concurrent mutation (TOCTOU)
//     while the worker validates or renders VEX/VPK2 payloads.
//   - For OP_RENDER, the produced out_vmo holds width * height * 4 bytes of native 32-bit pixels,
//     is permanently sealed VMO_F_SEALED_RO (NX), and is granted with
//     RIGHT_READ | RIGHT_MAP | RIGHT_INSPECT | RIGHT_DUP | RIGHT_TRANSFER (no WRITE/EXEC/CONTROL).

import "l0/ipc_types.asm" as ipc

// ---- Capability Slot & Protocol Constants ----
HANDLE_VEX_CTL      = (1 << 16) | 3         // Slot 3 (gen=1): worker control ChannelEnd
VEX_MAGIC           = 0x31584556            // "VEX1" little-endian

MAX_INPUT_BYTES     = 16777216              // 16 MiB max attached input VmObj (.vpk)
MAX_VEX_BYTES       = 262144                // 256 KiB max single .vex document
MAX_RENDER_DIM      = 2048                  // Max render axis (2048x2048x4 = 16 MiB pixel cap)
MAX_RENDER_PIXELS   = 4194304               // 4M pixels max per confined render

// ---- Request Opcodes (VexRequest.op) ----
OP_VALIDATE         = 1                     // RO .vex in_vmo -> diag + canvas_w/h + frame_count + duration_ms
OP_VERIFY_VPK2      = 2                     // RO .vpk in_vmo -> entry_count + unique_payloads + crc32c
OP_RENDER           = 3                     // RO .vex in_vmo + (width, height, tint_argb, time_ms, frame_idx) -> sealed RO NX out_vmo

// ---- Frozen 48-Byte Request Payload (align 8) ----
struct VexRequest, layout=c
    magic:      u32                         // +0x00  VEX_MAGIC ("VEX1")
    op:         u16                         // +0x04  OP_VALIDATE / OP_VERIFY_VPK2 / OP_RENDER
    flags:      u16                         // +0x06  OP_RENDER flags (RENDER_STRETCH | RENDER_DEFLATE), 0 otherwise
    in_len:     u64                         // +0x08  byte length of attached input VmObj
    width:      u32                         // +0x10  target width (OP_RENDER)
    height:     u32                         // +0x14  target height (OP_RENDER)
    tint_argb:  u32                         // +0x18  tint ARGB32 (OP_RENDER)
    time_ms:    u32                         // +0x1C  animation timestamp ms (OP_RENDER)
    frame_idx:  u32                         // +0x20  explicit frame index or vector.FRAME_AUTO (0xFFFFFFFF)
    reserved0:  u32                         // +0x24  reserved (must be 0)
    reserved1:  u64                         // +0x28  reserved (must be 0)
end

assert VexRequest.SIZE == 48
assert VexRequest.ALIGN == 8
assert VexRequest.magic == 0
assert VexRequest.op == 4
assert VexRequest.flags == 6
assert VexRequest.in_len == 8
assert VexRequest.width == 16
assert VexRequest.height == 20
assert VexRequest.tint_argb == 24
assert VexRequest.time_ms == 28
assert VexRequest.frame_idx == 32
assert VexRequest.reserved0 == 36
assert VexRequest.reserved1 == 40
assert VexRequest.SIZE <= ipc.CHAN_MAX_MSG_BYTES

// ---- Frozen 64-Byte Reply Payload (align 8) ----
struct VexReply, layout=c
    magic:           u32                    // +0x00  VEX_MAGIC ("VEX1")
    status:          u32                    // +0x04  0 (OK) or vpk2.ERR_* / vector.ERR_*
    out_len:         u64                    // +0x08  byte length of attached sealed RO pixel out_vmo (OP_RENDER) or 0
    diag_line:       u32                    // +0x10  1-based diagnostic line on validation error (else 0)
    diag_col:        u32                    // +0x14  1-based diagnostic column on validation error (else 0)
    canvas_w:        u32                    // +0x18  rounded canvas width in px (OP_VALIDATE)
    canvas_h:        u32                    // +0x1C  rounded canvas height in px (OP_VALIDATE)
    frame_count:     u32                    // +0x20  animation frame count (OP_VALIDATE)
    duration_ms:     u32                    // +0x24  total animation duration in ms (OP_VALIDATE)
    entry_count:     u32                    // +0x28  VPK2 entry count (OP_VERIFY_VPK2)
    unique_payloads: u32                    // +0x2C  VPK2 unique payload count (OP_VERIFY_VPK2)
    crc32c:          u32                    // +0x30  Castagnoli CRC32C (OP_VERIFY_VPK2)
    width:           u32                    // +0x34  rendered width in px (OP_RENDER)
    height:          u32                    // +0x38  rendered height in px (OP_RENDER)
    reserved:        u32                    // +0x3C  reserved (0)
end

assert VexReply.SIZE == 64
assert VexReply.ALIGN == 8
assert VexReply.magic == 0
assert VexReply.status == 4
assert VexReply.out_len == 8
assert VexReply.diag_line == 16
assert VexReply.diag_col == 20
assert VexReply.canvas_w == 24
assert VexReply.canvas_h == 28
assert VexReply.frame_count == 32
assert VexReply.duration_ms == 36
assert VexReply.entry_count == 40
assert VexReply.unique_payloads == 44
assert VexReply.crc32c == 48
assert VexReply.width == 52
assert VexReply.height == 56
assert VexReply.reserved == 60
assert VexReply.SIZE <= ipc.CHAN_MAX_MSG_BYTES
