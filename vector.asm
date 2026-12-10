// user/vex/vector.asm — Authoritative VEX v1 Vector Graphics Engine & VPK2 Icon Pack Reader
// Dependencies: std/gfx/blit.asm, std/gfx/png.asm, std/compress/deflate.asm, std/enc/codec.asm,
//               user/lib/gfx/math.asm, user/lib/gfx/color.asm, user/lib/gfx/blur_shadow.asm,
//               user/vex/vector_rast.asm, user/vex/vector_parse.asm
// Pure dual-arch (`sysv_x64` + `aapcs64`), 100% PIC, pure integer (`--no-simd`), 0 bytes emitted on import.
// Conforms to docs/spec/13-vex-vector-format.md.
// Regions: rodata, text

import "std/gfx/blit.asm" as blit
import "std/compress/deflate.asm" as deflate
import "user/lib/gfx/math.asm" as math
import "user/lib/gfx/color.asm" as color
import "user/vex/vector_rast.asm" as rast
import "user/vex/vector_parse.asm" as parse

// ============================================================================
// Public Constants & Error Codes
// ============================================================================

ERR_OK             = rast.ERR_OK
ERR_SYNTAX         = rast.ERR_SYNTAX
ERR_UNSUPPORTED    = rast.ERR_UNSUPPORTED
ERR_RANGE          = rast.ERR_RANGE
ERR_LIMIT          = rast.ERR_LIMIT
ERR_UNBALANCED     = rast.ERR_UNBALANCED
ERR_INVALID_REF    = rast.ERR_INVALID_REF
ERR_NOT_FOUND      = rast.ERR_NOT_FOUND
ERR_OUT_OF_MEMORY  = rast.ERR_OUT_OF_MEMORY
ERR_BAD_ARG        = rast.ERR_BAD_ARG

RENDER_STRETCH     = rast.RENDER_STRETCH
RENDER_DEFLATE     = rast.RENDER_DEFLATE

PACK_KIND_RAW            = rast.PACK_KIND_RAW
PACK_KIND_DEFLATE        = rast.PACK_KIND_DEFLATE
PACK_FLAG_SYMBOLIC       = rast.PACK_FLAG_SYMBOLIC
PACK_FLAG_COLOR          = rast.PACK_FLAG_COLOR

LOOP_INFINITE            = rast.LOOP_INFINITE
LOOP_ONCE                = rast.LOOP_ONCE
LOOP_PINGPONG            = rast.LOOP_PINGPONG
LOOP_COUNT               = rast.LOOP_COUNT

DOC_FLAG_HAS_HOTSPOT     = rast.DOC_FLAG_HAS_HOTSPOT
DOC_FLAG_ANIM_FRAMES     = rast.DOC_FLAG_ANIM_FRAMES
DOC_FLAG_ANIM_CONTINUOUS = rast.DOC_FLAG_ANIM_CONTINUOUS

FRAME_AUTO               = rast.FRAME_AUTO
MAX_FRAMES               = rast.MAX_FRAMES

// ============================================================================
// Canonical Public Structs (layout=c, compile-time assert verified)
// ============================================================================

struct PackEntry, layout=c
    payload_ptr:  u64       // +0
    payload_len:  u32       // +8
    raw_len:      u32       // +12
    kind:         u8        // +16
    flags:        u8        // +17
    nominal_size: u16       // +18
    _pad:         u32       // +20
end
assert PackEntry.SIZE         == 24
assert PackEntry.ALIGN        == 8
assert PackEntry.payload_ptr  == 0
assert PackEntry.payload_len  == 8
assert PackEntry.raw_len      == 12
assert PackEntry.kind         == 16
assert PackEntry.flags        == 17
assert PackEntry.nominal_size == 18

struct Diagnostic, layout=c
    error_code: u32         // +0
    line:       u32         // +4
    column:     u32         // +8
    _pad:       u32         // +12
end
assert Diagnostic.SIZE       == 16
assert Diagnostic.ALIGN      == 4
assert Diagnostic.error_code == 0
assert Diagnostic.line       == 4
assert Diagnostic.column     == 8

struct RenderSpec, layout=c
    src_ptr:     u64        // +0
    src_len:     u64        // +8
    scratch_ptr: u64        // +16
    scratch_len: u64        // +24
    dst_x:       i32        // +32
    dst_y:       i32        // +36
    dst_width:   i32        // +40
    dst_height:  i32        // +44
    tint_argb:   u32        // +48
    flags:       u32        // +52
    out_diag:    u64        // +56
end
assert RenderSpec.SIZE        == 64
assert RenderSpec.ALIGN       == 8
assert RenderSpec.src_ptr     == 0
assert RenderSpec.src_len     == 8
assert RenderSpec.scratch_ptr == 16
assert RenderSpec.scratch_len == 24
assert RenderSpec.dst_x       == 32
assert RenderSpec.dst_y       == 36
assert RenderSpec.dst_width   == 40
assert RenderSpec.dst_height  == 44
assert RenderSpec.tint_argb   == 48
assert RenderSpec.flags       == 52
assert RenderSpec.out_diag    == 56

struct DocumentInfo, layout=c
    canvas_w_q16:      i64  // +0
    canvas_h_q16:      i64  // +8
    hotspot_x_q16:     i64  // +16
    hotspot_y_q16:     i64  // +24
    frame_count:       u32  // +32
    total_duration_ms: u32  // +36
    loop_mode:         u16  // +40
    loop_count:        u16  // +42
    flags:             u32  // +44
end
assert DocumentInfo.SIZE              == 48
assert DocumentInfo.ALIGN             == 8
assert DocumentInfo.canvas_w_q16      == 0
assert DocumentInfo.canvas_h_q16      == 8
assert DocumentInfo.hotspot_x_q16     == 16
assert DocumentInfo.hotspot_y_q16     == 24
assert DocumentInfo.frame_count       == 32
assert DocumentInfo.total_duration_ms == 36
assert DocumentInfo.loop_mode         == 40
assert DocumentInfo.loop_count        == 42
assert DocumentInfo.flags             == 44
assert DocumentInfo.SIZE              == parse.DocMeta.SIZE
assert DocumentInfo.canvas_w_q16      == parse.DocMeta.canvas_w_q16
assert DocumentInfo.canvas_h_q16      == parse.DocMeta.canvas_h_q16
assert DocumentInfo.hotspot_x_q16     == parse.DocMeta.hotspot_x_q16
assert DocumentInfo.hotspot_y_q16     == parse.DocMeta.hotspot_y_q16
assert DocumentInfo.frame_count       == parse.DocMeta.frame_count
assert DocumentInfo.total_duration_ms == parse.DocMeta.total_duration_ms
assert DocumentInfo.loop_mode         == parse.DocMeta.loop_mode
assert DocumentInfo.loop_count        == parse.DocMeta.loop_count
assert DocumentInfo.flags             == parse.DocMeta.flags

struct FrameTiming, layout=c
    frame_index:    u32     // +0
    delay_ms:       u32     // +4
    next_change_ms: u32     // +8
    finished:       u32     // +12
end
assert FrameTiming.SIZE           == 16
assert FrameTiming.ALIGN          == 4
assert FrameTiming.frame_index    == 0
assert FrameTiming.delay_ms       == 4
assert FrameTiming.next_change_ms == 8
assert FrameTiming.finished       == 12
assert FrameTiming.SIZE           == parse.FrameTime.SIZE
assert FrameTiming.frame_index    == parse.FrameTime.frame_index
assert FrameTiming.delay_ms       == parse.FrameTime.delay_ms
assert FrameTiming.next_change_ms == parse.FrameTime.next_change_ms
assert FrameTiming.finished       == parse.FrameTime.finished

struct _SrcPrep, layout=c
    src_ptr: u64            // +0
    src_len: u64            // +8
    ar_base: u64            // +16
    ar_end:  u64            // +24
end
assert _SrcPrep.SIZE == 32

// ============================================================================
// Public Routine Contracts
// ============================================================================

contract _prepare_source
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, flags
    stack_max 512
    stack_net 0
end

// pack_find(pack_ptr: *const u8, pack_len: u64, name_ptr: *const u8, name_len: u64, out_entry: *PackEntry) -> err: u64
// hydro: function pack_find(pack_ptr: *const u8, pack_len: u64, name_ptr: *const u8, name_len: u64, out_entry: *PackEntry): u64
contract pack_find
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, flags
    stack_max 192
    stack_net 0
end

// validate(src_ptr: *const u8, src_len: u64, out_diag: *Diagnostic) -> err: u64
// hydro: function validate(src_ptr: *const u8, src_len: u64, out_diag: *Diagnostic): u64
contract validate
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, flags
    stack_max 15360
    stack_net 0
end

// inspect(spec: *const RenderSpec, out_info: *DocumentInfo) -> err: u64
// hydro: function inspect(spec: *const RenderSpec, out_info: *DocumentInfo): u64
contract inspect
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, flags
    stack_max 2048
    stack_net 0
end

// frame_at(spec: *const RenderSpec, time_ms: u32, out_timing: *FrameTiming) -> err: u64
// hydro: function frame_at(spec: *const RenderSpec, time_ms: u32, out_timing: *FrameTiming): u64
contract frame_at
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, flags
    stack_max 3072
    stack_net 0
end

// render_at(surface: *blit.BlitSurface, spec: *const RenderSpec, time_ms: u32, frame_idx: u32) -> err: u64
// hydro: function render_at(surface: *blit.BlitSurface, spec: *const RenderSpec, time_ms: u32, frame_idx: u32): u64
contract render_at
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, flags
    stack_max 6144
    stack_net 0
end

// render(surface: *blit.BlitSurface, spec: *const RenderSpec) -> err: u64
// hydro: function render(surface: *blit.BlitSurface, spec: *const RenderSpec): u64
contract render
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0
    clobbers  abi.arg0, abi.arg1, abi.arg2, abi.arg3, abi.arg4, abi.arg5, abi.ret1, abi.t0, abi.t1, flags
    stack_max 6144
    stack_net 0
end

// ============================================================================
// Regions (zero bytes emitted on import)
// ============================================================================

region rodata, align=8
emit rast.rodata
emit parse.rodata
end

region text, align=16
emit rast.text
emit parse.text

// pack_find(pack_ptr, pack_len, name_ptr, name_len, out_entry) -> err: u64
// Exact O(log N) binary search over VPK2 archive matching user/vex/pack/vpk2.hydro byte-for-byte.
pack_find:
    do
        let pk_in @ abi.arg0, pklen_in @ abi.arg1, nm_in @ abi.arg2, nmlen_in @ abi.arg3, out_in @ abi.arg4
        let a0 @ abi.arg0, a1 @ abi.arg1
        let r0 @ abi.ret0
        let t0 @ abi.t0, t1 @ abi.t1

        if pk_in == 0 then
            r0 = ERR_BAD_ARG
            ret
        end
        if nm_in == 0 then
            r0 = ERR_BAD_ARG
            ret
        end
        if nmlen_in == 0 then
            r0 = ERR_BAD_ARG
            ret
        end
        if out_in == 0 then
            r0 = ERR_BAD_ARG
            ret
        end
        if pklen_in <u 32 then
            r0 = ERR_SYNTAX
            ret
        end

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(pk: u64, pklen: u64, nm: u64, nmlen: u64, out_e: u64, cnt: u64, str_off: u64, str_len: u64, pay_off: u64, tot_b: u64, lo: u64, hi: u64, mid: u64, ent: u64), align 16
            let e_str @ abi.s0, e_len @ abi.s1, cmp_i @ abi.s2, cmp_min @ abi.s3, ch0 @ abi.s4, ch1 @ abi.s5

            mem64[stack + frame.pk] = pk_in
            mem64[stack + frame.pklen] = pklen_in
            mem64[stack + frame.nm] = nm_in
            mem64[stack + frame.nmlen] = nmlen_in
            mem64[stack + frame.out_e] = out_in

            // Validate VPK2 header magic ("VPK2" = 0x324B5056 LE) & version == 1
            a0 := pk_in
            a1 = 0
            invoke math.read_le32_u
            movi @t0, 0x324B5056
            if r0:32 ~= t0:32 then
                r0 = ERR_SYNTAX
                goto .done
            end

            a0 = mem64[stack + frame.pk]
            a1 = 4
            invoke math.read_le16_u
            if r0 ~= 1 then
                r0 = ERR_UNSUPPORTED
                goto .done
            end

            // Read entry_count (+8), strings_off (+12), strings_len (+16), payloads_off (+20), total_bytes (+24)
            a0 = mem64[stack + frame.pk]
            a1 = 8
            invoke math.read_le32_u
            mem64[stack + frame.cnt] = r0

            a0 = mem64[stack + frame.pk]
            a1 = 12
            invoke math.read_le32_u
            mem64[stack + frame.str_off] = r0

            a0 = mem64[stack + frame.pk]
            a1 = 16
            invoke math.read_le32_u
            mem64[stack + frame.str_len] = r0

            a0 = mem64[stack + frame.pk]
            a1 = 20
            invoke math.read_le32_u
            mem64[stack + frame.pay_off] = r0

            a0 = mem64[stack + frame.pk]
            a1 = 24
            invoke math.read_le32_u
            mem64[stack + frame.tot_b] = r0

            // Bounds-check all header offsets
            t0 = mem64[stack + frame.pklen]
            if r0 >u t0 then
                r0 = ERR_SYNTAX
                goto .done
            end
            if r0 <u 32 then
                r0 = ERR_SYNTAX
                goto .done
            end

            // 32 + cnt * 24 <= str_off
            t0 = mem64[stack + frame.cnt]
            t1 = 24
            t0 *= t1
            t0 += 32
            t1 = mem64[stack + frame.str_off]
            if t0 >u t1 then
                r0 = ERR_SYNTAX
                goto .done
            end

            // str_off + str_len <= pay_off <= tot_b
            t0 = mem64[stack + frame.str_len]
            t0 += t1
            if t0 <u t1 then
                r0 = ERR_SYNTAX
                goto .done
            end
            t1 = mem64[stack + frame.pay_off]
            if t0 >u t1 then
                r0 = ERR_SYNTAX
                goto .done
            end
            t0 = mem64[stack + frame.tot_b]
            if t1 >u t0 then
                r0 = ERR_SYNTAX
                goto .done
            end

            // Binary search [lo=0, hi=cnt)
            t0 = 0
            mem64[stack + frame.lo] = t0
            t1 = mem64[stack + frame.cnt]
            mem64[stack + frame.hi] = t1

            while t0 <u t1 do
                // mid = lo + ((hi - lo) >> 1)
                a0 := t1
                a0 -= t0
                a0 >>= 1
                a0 += t0
                mem64[stack + frame.mid] = a0

                // ent = pk + 32 + mid * 24
                a1 = 24
                a0 *= a1
                a0 += 32
                t0 = mem64[stack + frame.pk]
                a0 += t0
                mem64[stack + frame.ent] = a0

                // name_off (+0: u32), name_len (+4: u16)
                a1 = 0
                invoke math.read_le32_u
                e_str := r0
                a0 = mem64[stack + frame.ent]
                a1 = 4
                invoke math.read_le16_u
                e_len := r0

                // Bounds check name_off + name_len <= str_len
                t0 := e_str
                t0 += e_len
                if t0 <u e_str then
                    r0 = ERR_SYNTAX
                    goto .done
                end
                t1 = mem64[stack + frame.str_len]
                if t0 >u t1 then
                    r0 = ERR_SYNTAX
                    goto .done
                end

                t0 = mem64[stack + frame.pk]
                t1 = mem64[stack + frame.str_off]
                e_str += t0
                e_str += t1

                // Lexicographical compare e_str[0..e_len) vs nm[0..nmlen)
                cmp_min := e_len
                t0 = mem64[stack + frame.nmlen]
                if t0 <u cmp_min then
                    cmp_min := t0
                end

                a0 = mem64[stack + frame.nm]
                cmp_i = 0
                ch0 = 0
                ch1 = 0
                while cmp_i <u cmp_min do
                    ch0 = mem8[e_str + cmp_i]
                    ch1 = mem8[a0 + cmp_i]
                    if ch0 ~= ch1 then
                        goto .cmp_done
                    end
                    cmp_i += 1
                end
                // Prefix equal: compare lengths
                ch0 := e_len
                ch1 = mem64[stack + frame.nmlen]

            .cmp_done:
                if ch0 == ch1 then
                    // Match! Validate kind & payload bounds and populate PackEntry
                    a0 = mem64[stack + frame.ent]
                    ch0 = mem8[a0 + 6]          // kind
                    if ch0 ~= PACK_KIND_RAW then
                        if ch0 ~= PACK_KIND_DEFLATE then
                            r0 = ERR_UNSUPPORTED
                            goto .done
                        end
                    end

                    // payload_off (+8: u32), payload_len (+12: u32)
                    a1 = 8
                    invoke math.read_le32_u
                    e_str := r0                 // payload_off
                    a0 = mem64[stack + frame.ent]
                    a1 = 12
                    invoke math.read_le32_u
                    e_len := r0                 // payload_len

                    // Bounds check pay_off + payload_off + payload_len <= tot_b
                    t0 = mem64[stack + frame.pay_off]
                    t1 := t0
                    t1 += e_str
                    if t1 <u t0 then
                        r0 = ERR_SYNTAX
                        goto .done
                    end
                    t0 := t1
                    t0 += e_len
                    if t0 <u t1 then
                        r0 = ERR_SYNTAX
                        goto .done
                    end
                    a0 = mem64[stack + frame.tot_b]
                    if t0 >u a0 then
                        r0 = ERR_SYNTAX
                        goto .done
                    end

                    // Populate out_entry
                    cmp_i = mem64[stack + frame.out_e]
                    t0 = mem64[stack + frame.pk]
                    t1 += t0                    // payload_ptr
                    mem64[cmp_i + PackEntry.payload_ptr] = t1
                    mem32[cmp_i + PackEntry.payload_len] = e_len:32

                    a0 = mem64[stack + frame.ent]
                    a1 = 16
                    invoke math.read_le32_u     // raw_len
                    mem32[cmp_i + PackEntry.raw_len] = r0:32

                    a0 = mem64[stack + frame.ent]
                    t0 = mem8[a0 + 6]           // kind
                    mem8[cmp_i + PackEntry.kind] = t0
                    t0 = mem8[a0 + 7]           // flags
                    mem8[cmp_i + PackEntry.flags] = t0

                    a1 = 20
                    invoke math.read_le16_u     // nominal_size
                    mem16[cmp_i + PackEntry.nominal_size] = r0
                    t0 = 0
                    mem32[cmp_i + PackEntry._pad] = t0:32

                    r0 = ERR_OK
                    goto .done
                elseif ch0 <u ch1 then
                    // entry < target -> lo = mid + 1
                    t0 = mem64[stack + frame.mid]
                    t0 += 1
                    mem64[stack + frame.lo] = t0
                    t1 = mem64[stack + frame.hi]
                else
                    // entry > target -> hi = mid
                    t1 = mem64[stack + frame.mid]
                    mem64[stack + frame.hi] = t1
                    t0 = mem64[stack + frame.lo]
                end
            end

            r0 = ERR_NOT_FOUND
        .done:
        end
        ret
    end

// validate(src_ptr: *const u8, src_len: u64, out_diag: *Diagnostic) -> err: u64
validate:
    do
        let src_in @ abi.arg0, slen_in @ abi.arg1, diag_in @ abi.arg2
        let a0 @ abi.arg0
        let r0 @ abi.ret0
        let t0 @ abi.t0, t1 @ abi.t1

        if diag_in ~= 0 then
            t0 = 0
            mem64[diag_in + 0] = t0
            mem64[diag_in + 8] = t0
        end
        if src_in == 0 then
            if diag_in ~= 0 then
                t0 = ERR_BAD_ARG
                mem32[diag_in + Diagnostic.error_code] = t0:32
            end
            r0 = ERR_BAD_ARG
            ret
        end

        // RenderCtx (504 B) + 384 * 8 B compact defs table (3072 B) = 3576 B (<= 3900 B AArch64 safe!)
        frame save abi.lr, abi.s0, abi.s1, abi.s2, locals(ctx_buf: u8[504], defs_buf: u8[3072]), align 16
            let diag @ abi.s0, src_s @ abi.s1, slen_s @ abi.s2
            diag := diag_in
            src_s := src_in
            slen_s := slen_in

            // Zero RenderCtx
            addr_stack @a0, frame.ctx_buf
            t0 = 0
            t1 = 0
            while t1 <u rast.RenderCtx.SIZE do
                mem64[a0 + t1] = t0
                t1 += 8
            end

            mem64[a0 + rast.RenderCtx.src_ptr] = src_s
            mem64[a0 + rast.RenderCtx.src_len] = slen_s
            t0 = 1
            mem32[a0 + rast.RenderCtx.validate_only] = t0:32
            mem32[a0 + rast.RenderCtx.line] = t0:32
            mem32[a0 + rast.RenderCtx.col] = t0:32

            addr_stack @t1, frame.defs_buf
            mem64[a0 + rast.RenderCtx.defs_ptr] = t1
            movi @t0, 384
            mem32[a0 + rast.RenderCtx.defs_cap] = t0:32

            invoke parse._validate_s2

            if r0 ~= 0 then
                r0 = ERR_OK
            else
                addr_stack @a0, frame.ctx_buf
                t0:32 = mem32[a0 + rast.RenderCtx.err_code]
                if t0 == 0 then
                    t0 = ERR_SYNTAX
                end
                if diag ~= 0 then
                    mem32[diag + Diagnostic.error_code] = t0:32
                    t1:32 = mem32[a0 + rast.RenderCtx.err_line]
                    mem32[diag + Diagnostic.line] = t1:32
                    t1:32 = mem32[a0 + rast.RenderCtx.err_col]
                    mem32[diag + Diagnostic.column] = t1:32
                end
                r0 := t0
            end
        end
        ret
    end

// _prepare_source(spec: *const RenderSpec, require_scratch: u64, out_prep: *_SrcPrep) -> err: u64
// Validates spec/src_ptr, zeroes optional out_diag, optionally inflates RENDER_DEFLATE into scratch.
_prepare_source:
    do
        let spec_in @ abi.arg0, req_in @ abi.arg1, prep_in @ abi.arg2
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let r0 @ abi.ret0, r1 @ abi.ret1
        let t0 @ abi.t0, t1 @ abi.t1

        if spec_in == 0 then
            r0 = ERR_BAD_ARG
            ret
        end
        t0 = mem64[spec_in + RenderSpec.out_diag]
        if t0 ~= 0 then
            t1 = 0
            mem64[t0 + 0] = t1
            mem64[t0 + 8] = t1
        end
        if prep_in == 0 then
            r0 = ERR_BAD_ARG
            ret
        end

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, align 16
            let spec @ abi.s0, prep @ abi.s1, ar_base @ abi.s2, ar_end @ abi.s3, req @ abi.s4
            spec := spec_in
            prep := prep_in
            req := req_in

            t0 = mem64[spec + RenderSpec.src_ptr]
            if t0 == 0 then
                r0 = ERR_BAD_ARG
                goto .ret_err
            end
            mem64[prep + _SrcPrep.src_ptr] = t0
            t0 = mem64[spec + RenderSpec.src_len]
            mem64[prep + _SrcPrep.src_len] = t0
            t0 = 0
            mem64[prep + _SrcPrep.ar_base] = t0
            mem64[prep + _SrcPrep.ar_end] = t0

            // Scratch arena is required when require_scratch != 0 OR (flags & RENDER_DEFLATE) != 0
            t0:32 = mem32[spec + RenderSpec.flags]
            t0 &= RENDER_DEFLATE
            t1 := t0
            t1 |= req
            if t1 ~= 0 then
                ar_base = mem64[spec + RenderSpec.scratch_ptr]
                t1 = mem64[spec + RenderSpec.scratch_len]
                if ar_base == 0 then
                    r0 = ERR_OUT_OF_MEMORY
                    goto .ret_err
                end
                ar_end := ar_base
                ar_end += t1
                if ar_end <u ar_base then
                    r0 = ERR_BAD_ARG
                    goto .ret_err
                end
                ar_base += 7
                ar_base &= -8
                if ar_base >=u ar_end then
                    r0 = ERR_OUT_OF_MEMORY
                    goto .ret_err
                end

                // Optional raw-deflate decompression into start of arena
                if t0 ~= 0 then
                    t1 := ar_end
                    t1 -= ar_base
                    movi @a0, deflate.DEFLATE_SCRATCH_BYTES + 64
                    if t1 <u a0 then
                        r0 = ERR_OUT_OF_MEMORY
                        goto .ret_err
                    end
                    a4 := ar_end
                    movi @a0, deflate.DEFLATE_SCRATCH_BYTES
                    a4 -= a0
                    a4 &= -8
                    a3 := a4
                    a3 -= ar_base               // dst_cap
                    movi @a0, rast.MAX_SOURCE_BYTES
                    if a3 >u a0 then
                        a3 := a0
                    end
                    a0 = mem64[prep + _SrcPrep.src_ptr]
                    a1 = mem64[prep + _SrcPrep.src_len]
                    a2 := ar_base
                    invoke deflate.decompress
                    if r1 == 0 then
                        r0 = ERR_SYNTAX
                        goto .ret_err
                    end
                    mem64[prep + _SrcPrep.src_ptr] = ar_base
                    mem64[prep + _SrcPrep.src_len] = r0
                    ar_base += r0
                    ar_base += 7
                    ar_base &= -8
                end

                mem64[prep + _SrcPrep.ar_base] = ar_base
                mem64[prep + _SrcPrep.ar_end] = ar_end
            end

            r0 = ERR_OK
            goto .done

        .ret_err:
            t1 = mem64[spec + RenderSpec.out_diag]
            if t1 ~= 0 then
                mem32[t1 + Diagnostic.error_code] = r0:32
            end
        .done:
        end
        ret
    end

// inspect(spec: *const RenderSpec, out_info: *DocumentInfo) -> err: u64
// Extracts canvas dimensions, hotspot, loop policy, frame count, duration, and animation flags.
// Supports RENDER_DEFLATE via spec.scratch_ptr; scratch_ptr may be 0 for uncompressed sources.
inspect:
    do
        let spec_in @ abi.arg0, info_in @ abi.arg1
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let r0 @ abi.ret0
        let t0 @ abi.t0, t1 @ abi.t1

        if info_in == 0 then
            r0 = ERR_BAD_ARG
            ret
        end
        t0 = 0
        t1 = 0
        while t1 <u DocumentInfo.SIZE do
            mem64[info_in + t1] = t0
            t1 += 8
        end

        frame save abi.lr, abi.s0, abi.s1, locals(prep: u8[32], ctx_buf: u8[504]), align 16
            let spec @ abi.s0, info @ abi.s1
            spec := spec_in
            info := info_in

            a0 := spec
            a1 = 0
            addr_stack @a2, frame.prep
            invoke _prepare_source
            if r0 ~= ERR_OK then
                goto .done
            end

            addr_stack @a0, frame.ctx_buf
            t0 = 0
            t1 = 0
            while t1 <u rast.RenderCtx.SIZE do
                mem64[a0 + t1] = t0
                t1 += 8
            end
            t0 = mem64[stack + frame.prep + _SrcPrep.src_ptr]
            mem64[a0 + rast.RenderCtx.src_ptr] = t0
            t0 = mem64[stack + frame.prep + _SrcPrep.src_len]
            mem64[a0 + rast.RenderCtx.src_len] = t0
            t0 = 1
            mem32[a0 + rast.RenderCtx.line] = t0:32
            mem32[a0 + rast.RenderCtx.col] = t0:32

            a1 := info
            a2 = 0
            invoke parse.scan_doc_meta
            if r0 ~= 0 then
                r0 = ERR_OK
            else
                addr_stack @a0, frame.ctx_buf
                t0:32 = mem32[a0 + rast.RenderCtx.err_code]
                if t0 == 0 then
                    t0 = ERR_SYNTAX
                end
                t1 = mem64[spec + RenderSpec.out_diag]
                if t1 ~= 0 then
                    mem32[t1 + Diagnostic.error_code] = t0:32
                    a1:32 = mem32[a0 + rast.RenderCtx.err_line]
                    mem32[t1 + Diagnostic.line] = a1:32
                    a1:32 = mem32[a0 + rast.RenderCtx.err_col]
                    mem32[t1 + Diagnostic.column] = a1:32
                end
                r0 := t0
            end
        .done:
        end
        ret
    end

// frame_at(spec: *const RenderSpec, time_ms: u32, out_timing: *FrameTiming) -> err: u64
// Resolves active frame index, frame delay, exact next_change_ms, and finished flag for `time_ms`.
frame_at:
    do
        let spec_in @ abi.arg0, tm_in @ abi.arg1, out_in @ abi.arg2
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
        let r0 @ abi.ret0
        let t0 @ abi.t0, t1 @ abi.t1

        if out_in == 0 then
            r0 = ERR_BAD_ARG
            ret
        end
        t0 = 0
        mem64[out_in + 0] = t0
        mem64[out_in + 8] = t0

        frame save abi.lr, abi.s0, abi.s1, abi.s2, locals(prep: u8[32], info: u8[48], ctx_buf: u8[504], delays: u8[1024]), align 16
            let spec @ abi.s0, tm @ abi.s1, out_t @ abi.s2
            spec := spec_in
            tm:32 := tm_in:32
            out_t := out_in

            a0 := spec
            a1 = 0
            addr_stack @a2, frame.prep
            invoke _prepare_source
            if r0 ~= ERR_OK then
                goto .done
            end

            addr_stack @a0, frame.ctx_buf
            t0 = 0
            t1 = 0
            while t1 <u rast.RenderCtx.SIZE do
                mem64[a0 + t1] = t0
                t1 += 8
            end
            t0 = mem64[stack + frame.prep + _SrcPrep.src_ptr]
            mem64[a0 + rast.RenderCtx.src_ptr] = t0
            t0 = mem64[stack + frame.prep + _SrcPrep.src_len]
            mem64[a0 + rast.RenderCtx.src_len] = t0
            t0 = 1
            mem32[a0 + rast.RenderCtx.line] = t0:32
            mem32[a0 + rast.RenderCtx.col] = t0:32

            addr_stack @a1, frame.info
            addr_stack @a2, frame.delays
            invoke parse.scan_doc_meta
            if r0 == 0 then
                addr_stack @a0, frame.ctx_buf
                t0:32 = mem32[a0 + rast.RenderCtx.err_code]
                if t0 == 0 then
                    t0 = ERR_SYNTAX
                end
                t1 = mem64[spec + RenderSpec.out_diag]
                if t1 ~= 0 then
                    mem32[t1 + Diagnostic.error_code] = t0:32
                    a1:32 = mem32[a0 + rast.RenderCtx.err_line]
                    mem32[t1 + Diagnostic.line] = a1:32
                    a1:32 = mem32[a0 + rast.RenderCtx.err_col]
                    mem32[t1 + Diagnostic.column] = a1:32
                end
                r0 := t0
                goto .done
            end

            addr_stack @a0, frame.delays
            addr_stack @a1, frame.info
            a2 := tm
            a3 := out_t
            invoke parse.resolve_frame_timing
            r0 = ERR_OK
        .done:
        end
        ret
    end

// render(surface: *blit.BlitSurface, spec: *const RenderSpec) -> err: u64
// Legacy static entry point: delegates directly to render_at(surface, spec, 0, FRAME_AUTO).
render:
    do
        let a2 @ abi.arg2, a3 @ abi.arg3
        a2 = 0
        movi @a3, FRAME_AUTO
        tail_invoke render_at
    end

// render_at(surface: *blit.BlitSurface, spec: *const RenderSpec, time_ms: u32, frame_idx: u32) -> err: u64
// 100% Transactional: validates EVERY frame, renders selected frame / continuous phase into scratch-carved
// staging RGBA buffer, and ONLY composites onto destination `surface` if the entire document succeeds!
render_at:
    do
        let surf_in @ abi.arg0, spec_in @ abi.arg1, tm_in @ abi.arg2, fidx_in @ abi.arg3
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
        let r0 @ abi.ret0, r1 @ abi.ret1
        let t0 @ abi.t0, t1 @ abi.t1

        if spec_in == 0 then
            r0 = ERR_BAD_ARG
            ret
        end
        // Zero optional Diagnostic upfront
        t0 = mem64[spec_in + RenderSpec.out_diag]
        if t0 ~= 0 then
            t1 = 0
            mem64[t0 + 0] = t1
            mem64[t0 + 8] = t1
        end
        if surf_in == 0 then
            r0 = ERR_BAD_ARG
            ret
        end
        t0 = mem64[surf_in + blit.BlitSurface.pixels]
        if t0 == 0 then
            r0 = ERR_BAD_ARG
            ret
        end

        frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(prep: u8[32], info: u8[48], timing: u8[16], surf: u64, spec: u64, diag: u64, tm_s: u64, fidx_s: u64, dst_x: i64, dst_y: i64, dst_w: u64, dst_h: u64, blks: u64, cx0: i64, cy0: i64, cx1: i64, cy1: i64, py: i64, px: i64, ar_mark: u64, tgt_f: u64, ph_q16: u64), align 16
            let ctx @ abi.s0, ar_base @ abi.s1, ar_end @ abi.s2, stage_p @ abi.s3, d_pix @ abi.s4, d_str @ abi.s5

            mem64[stack + frame.surf] = surf_in
            mem64[stack + frame.spec] = spec_in
            tm_in:32 := tm_in:32
            mem64[stack + frame.tm_s] = tm_in
            fidx_in:32 := fidx_in:32
            mem64[stack + frame.fidx_s] = fidx_in
            t0 = mem64[spec_in + RenderSpec.out_diag]
            mem64[stack + frame.diag] = t0

            // Validate target dimensions (Spec 13 §11: 1..8192 per axis, <= 16,777,216 pixels)
            t0:32 = mem32[spec_in + RenderSpec.dst_x]
            t0 <<= 32
            t0 >>>= 32
            mem64[stack + frame.dst_x] = t0
            t0:32 = mem32[spec_in + RenderSpec.dst_y]
            t0 <<= 32
            t0 >>>= 32
            mem64[stack + frame.dst_y] = t0

            t0:32 = mem32[spec_in + RenderSpec.dst_width]
            t0 <<= 32
            t0 >>>= 32
            t1:32 = mem32[spec_in + RenderSpec.dst_height]
            t1 <<= 32
            t1 >>>= 32
            if t0 <=s 0 then
                r0 = ERR_RANGE
                goto .ret_err
            end
            if t1 <=s 0 then
                r0 = ERR_RANGE
                goto .ret_err
            end
            movi @a0, rast.MAX_TARGET_DIM
            if t0 >u a0 then
                r0 = ERR_LIMIT
                goto .ret_err
            end
            if t1 >u a0 then
                r0 = ERR_LIMIT
                goto .ret_err
            end
            a1 := t0
            a1 *= t1
            movi @a0, rast.MAX_TARGET_PIXELS
            if a1 >u a0 then
                r0 = ERR_LIMIT
                goto .ret_err
            end
            mem64[stack + frame.dst_w] = t0
            mem64[stack + frame.dst_h] = t1

            // Validate source, scratch arena, and optional RENDER_DEFLATE decompression
            a0 = mem64[stack + frame.spec]
            a1 = 1
            addr_stack @a2, frame.prep
            invoke _prepare_source
            if r0 ~= ERR_OK then
                goto .done
            end

            ar_base = mem64[stack + frame.prep + _SrcPrep.ar_base]
            ar_end = mem64[stack + frame.prep + _SrcPrep.ar_end]

            // Carve RenderCtx (504 B) at ar_base
            t0 := ar_end
            t0 -= ar_base
            if t0 <u rast.RenderCtx.SIZE then
                r0 = ERR_OUT_OF_MEMORY
                goto .ret_err
            end
            ctx := ar_base
            ar_base += rast.RenderCtx.SIZE
            t0 = 0
            t1 = 0
            while t1 <u rast.RenderCtx.SIZE do
                mem64[ctx + t1] = t0
                t1 += 8
            end

            mem64[ctx + rast.RenderCtx.arena_base] = ar_base
            mem64[ctx + rast.RenderCtx.arena_pos] = ar_base
            mem64[ctx + rast.RenderCtx.arena_end] = ar_end
            t0 = mem64[stack + frame.prep + _SrcPrep.src_ptr]
            mem64[ctx + rast.RenderCtx.src_ptr] = t0
            t0 = mem64[stack + frame.prep + _SrcPrep.src_len]
            mem64[ctx + rast.RenderCtx.src_len] = t0
            a0 = mem64[stack + frame.spec]
            t0:32 = mem32[a0 + RenderSpec.tint_argb]
            mem32[ctx + rast.RenderCtx.tint_argb] = t0:32
            t0:32 = mem32[a0 + RenderSpec.flags]
            mem32[ctx + rast.RenderCtx.flags] = t0:32
            t0 = 1
            mem32[ctx + rast.RenderCtx.line] = t0:32
            mem32[ctx + rast.RenderCtx.col] = t0:32

            // Pre-pass: temporarily carve 1024 B delays[256] from arena, scan metadata, resolve target_frame & phase_q16, then rewind!
            mem64[stack + frame.ar_mark] = ar_base
            a0 := ctx
            movi @a1, MAX_FRAMES * 4
            invoke rast.arena_alloc
            if r0 == 0 then
                r0 = ERR_OUT_OF_MEMORY
                goto .ret_err
            end
            d_pix := r0                         // temporary delays[256] pointer

            a0 := ctx
            addr_stack @a1, frame.info
            a2 := d_pix
            invoke parse.scan_doc_meta
            if r0 == 0 then
                t0:32 = mem32[ctx + rast.RenderCtx.err_code]
                if t0 == 0 then
                    t0 = ERR_SYNTAX
                end
                t1 = mem64[stack + frame.diag]
                if t1 ~= 0 then
                    mem32[t1 + Diagnostic.error_code] = t0:32
                    a0:32 = mem32[ctx + rast.RenderCtx.err_line]
                    mem32[t1 + Diagnostic.line] = a0:32
                    a0:32 = mem32[ctx + rast.RenderCtx.err_col]
                    mem32[t1 + Diagnostic.column] = a0:32
                end
                r0 := t0
                goto .done
            end

            // Resolve target_frame from frame_idx (FRAME_AUTO or explicit 0..frame_count-1)
            t0 = mem64[stack + frame.fidx_s]
            movi @t1, FRAME_AUTO
            if t0 == t1 then
                a0 := d_pix
                addr_stack @a1, frame.info
                a2 = mem64[stack + frame.tm_s]
                addr_stack @a3, frame.timing
                invoke parse.resolve_frame_timing
                t0:32 = mem32[stack + frame.timing + FrameTiming.frame_index]
                mem64[stack + frame.tgt_f] = t0
            else
                t1:32 = mem32[stack + frame.info + DocumentInfo.frame_count]
                if t0 >=u t1 then
                    r0 = ERR_RANGE
                    goto .ret_err
                end
                mem64[stack + frame.tgt_f] = t0
            end

            // Compute effective cycle duration for continuous `*_to` transforms:
            // explicit `duration MS` > sum of frame delays > 1000 ms default
            a1:32 = mem32[ctx + rast.RenderCtx.explicit_dur_ms]
            if a1 == 0 then
                a1:32 = mem32[stack + frame.info + DocumentInfo.total_duration_ms]
                if a1 == 0 then
                    movi @a1, rast.DEFAULT_ANIM_DUR_MS
                end
            end
            a0 = mem64[stack + frame.tm_s]
            a2 = mem16[stack + frame.info + DocumentInfo.loop_mode]
            a3 = mem16[stack + frame.info + DocumentInfo.loop_count]
            invoke parse.compute_phase_q16
            mem64[stack + frame.ph_q16] = r0

            // Rewind arena_pos (zero permanent overhead from delays[256]!) & reset lexer/meta state for full execution
            t0 = mem64[stack + frame.ar_mark]
            mem64[ctx + rast.RenderCtx.arena_pos] = t0
            t0 = 0
            mem64[ctx + rast.RenderCtx.pos] = t0
            mem64[ctx + rast.RenderCtx.hotspot_x_q16] = t0
            mem64[ctx + rast.RenderCtx.hotspot_y_q16] = t0
            mem32[ctx + rast.RenderCtx.cur_frame] = t0:32
            mem32[ctx + rast.RenderCtx.frame_total_ms] = t0:32
            mem32[ctx + rast.RenderCtx.explicit_dur_ms] = t0:32
            mem16[ctx + rast.RenderCtx.loop_mode] = t0
            mem16[ctx + rast.RenderCtx.loop_count] = t0
            mem32[ctx + rast.RenderCtx.doc_flags] = t0:32
            t0 = 1
            mem32[ctx + rast.RenderCtx.line] = t0:32
            mem32[ctx + rast.RenderCtx.col] = t0:32

            t0 = mem64[stack + frame.ph_q16]
            mem64[ctx + rast.RenderCtx.phase_q16] = t0
            t0 = mem64[stack + frame.tm_s]
            mem32[ctx + rast.RenderCtx.time_ms] = t0:32
            t0 = mem64[stack + frame.tgt_f]
            mem32[ctx + rast.RenderCtx.target_frame] = t0:32

            // Allocate staging surface (dst_w * dst_h * 4 bytes, zeroed = transparent!)
            a1 = mem64[stack + frame.dst_w]
            t0 = mem64[stack + frame.dst_h]
            a1 *= t0
            a1 <<= 2
            a0 := ctx
            invoke rast.arena_alloc_zero
            if r0 == 0 then
                r0 = ERR_OUT_OF_MEMORY
                goto .ret_err
            end
            stage_p := r0
            mem64[ctx + rast.RenderCtx.stage_pixels] = stage_p
            mem64[ctx + rast.RenderCtx.cur_pixels] = stage_p
            t0 = mem64[stack + frame.dst_w]
            mem32[ctx + rast.RenderCtx.stage_w] = t0:32
            mem32[ctx + rast.RenderCtx.cur_w] = t0:32
            t0 = mem64[stack + frame.dst_h]
            mem32[ctx + rast.RenderCtx.stage_h] = t0:32
            mem32[ctx + rast.RenderCtx.cur_h] = t0:32

            // Allocate state stack (34 * 416 B), clip stack (34 * 16 B), block stack (34 * 80 B)
            a0 := ctx
            movi @a1, 34 * rast.DrawState.SIZE
            invoke rast.arena_alloc
            if r0 == 0 then
                r0 = ERR_OUT_OF_MEMORY
                goto .ret_err
            end
            mem64[ctx + rast.RenderCtx.states_ptr] = r0
            a0 := r0
            invoke rast.state_init_default

            a0 := ctx
            movi @a1, 34 * rast.ClipEntry.SIZE
            invoke rast.arena_alloc
            if r0 == 0 then
                r0 = ERR_OUT_OF_MEMORY
                goto .ret_err
            end
            mem64[ctx + rast.RenderCtx.clips_ptr] = r0

            a0 := ctx
            movi @a1, 34 * parse.BlockFrame.SIZE
            invoke rast.arena_alloc
            if r0 == 0 then
                r0 = ERR_OUT_OF_MEMORY
                goto .ret_err
            end
            mem64[stack + frame.blks] = r0

            // Size defs/stops/pts/ctrs/edges tables smartly from remaining scratch space!
            t0 = mem64[ctx + rast.RenderCtx.arena_end]
            t1 = mem64[ctx + rast.RenderCtx.arena_pos]
            t0 -= t1                            // remaining bytes
            movi @t1, 1572864                   // >= 1.5 MiB remaining -> full 4096 defs + big geometry buffers
            if t0 >=u t1 then
                movi @a1, 4096
                mem32[ctx + rast.RenderCtx.defs_cap] = a1:32
                movi @a1, 4096
                mem32[ctx + rast.RenderCtx.stops_cap] = a1:32
                movi @a1, 16384
                mem32[ctx + rast.RenderCtx.pts_cap] = a1:32
                movi @a1, 1024
                mem32[ctx + rast.RenderCtx.ctrs_cap] = a1:32
                movi @a1, 16384
                mem32[ctx + rast.RenderCtx.edges_cap] = a1:32
            else
                movi @a1, 256
                mem32[ctx + rast.RenderCtx.defs_cap] = a1:32
                movi @a1, 1024
                mem32[ctx + rast.RenderCtx.stops_cap] = a1:32
                movi @a1, 4096
                mem32[ctx + rast.RenderCtx.pts_cap] = a1:32
                movi @a1, 512
                mem32[ctx + rast.RenderCtx.ctrs_cap] = a1:32
                movi @a1, 4096
                mem32[ctx + rast.RenderCtx.edges_cap] = a1:32
            end

            a0 := ctx
            a1:32 = mem32[ctx + rast.RenderCtx.defs_cap]
            a1 <<= 6
            invoke rast.arena_alloc
            if r0 == 0 then
                r0 = ERR_OUT_OF_MEMORY
                goto .ret_err
            end
            mem64[ctx + rast.RenderCtx.defs_ptr] = r0

            a0 := ctx
            a1:32 = mem32[ctx + rast.RenderCtx.stops_cap]
            a1 <<= 4
            invoke rast.arena_alloc
            if r0 == 0 then
                r0 = ERR_OUT_OF_MEMORY
                goto .ret_err
            end
            mem64[ctx + rast.RenderCtx.stops_ptr] = r0

            a0 := ctx
            a1:32 = mem32[ctx + rast.RenderCtx.pts_cap]
            a1 <<= 4
            invoke rast.arena_alloc
            if r0 == 0 then
                r0 = ERR_OUT_OF_MEMORY
                goto .ret_err
            end
            mem64[ctx + rast.RenderCtx.pts_ptr] = r0

            a0 := ctx
            a1:32 = mem32[ctx + rast.RenderCtx.ctrs_cap]
            a1 <<= 4
            invoke rast.arena_alloc
            if r0 == 0 then
                r0 = ERR_OUT_OF_MEMORY
                goto .ret_err
            end
            mem64[ctx + rast.RenderCtx.ctrs_ptr] = r0

            a0 := ctx
            a1:32 = mem32[ctx + rast.RenderCtx.edges_cap]
            a1 <<= 4
            invoke rast.arena_alloc
            if r0 == 0 then
                r0 = ERR_OUT_OF_MEMORY
                goto .ret_err
            end
            mem64[ctx + rast.RenderCtx.edges_ptr] = r0

            // Execute full VEX v1 document into staging surface!
            a0 := ctx
            a1 = mem64[stack + frame.blks]
            invoke parse.parse_document
            if r0 == 0 then
                t0:32 = mem32[ctx + rast.RenderCtx.err_code]
                if t0 == 0 then
                    t0 = ERR_SYNTAX
                end
                t1 = mem64[stack + frame.diag]
                if t1 ~= 0 then
                    mem32[t1 + Diagnostic.error_code] = t0:32
                    a0:32 = mem32[ctx + rast.RenderCtx.err_line]
                    mem32[t1 + Diagnostic.line] = a0:32
                    a0:32 = mem32[ctx + rast.RenderCtx.err_col]
                    mem32[t1 + Diagnostic.column] = a0:32
                end
                r0 := t0
                goto .done
            end

            // SUCCESS! Atomic transactional publication: composite stage_p -> destination surface!
            a0 = mem64[stack + frame.surf]
            d_pix = mem64[a0 + blit.BlitSurface.pixels]
            d_str:32 = mem32[a0 + blit.BlitSurface.stride_px]

            // Clamped clip bounds of destination surface
            t0:32 = mem32[a0 + blit.BlitSurface.clip_x0]
            t0 <<= 32
            t0 >>>= 32
            if t0 <s 0 then
                t0 = 0
            end
            mem64[stack + frame.cx0] = t0

            t0:32 = mem32[a0 + blit.BlitSurface.clip_y0]
            t0 <<= 32
            t0 >>>= 32
            if t0 <s 0 then
                t0 = 0
            end
            mem64[stack + frame.cy0] = t0

            t0:32 = mem32[a0 + blit.BlitSurface.clip_x1]
            t0 <<= 32
            t0 >>>= 32
            t1:32 = mem32[a0 + blit.BlitSurface.width]
            if t0 >s t1 then
                t0 := t1
            end
            mem64[stack + frame.cx1] = t0

            t0:32 = mem32[a0 + blit.BlitSurface.clip_y1]
            t0 <<= 32
            t0 >>>= 32
            t1:32 = mem32[a0 + blit.BlitSurface.height]
            if t0 >s t1 then
                t0 := t1
            end
            mem64[stack + frame.cy1] = t0

            t0 = 0
            mem64[stack + frame.py] = t0
            t1 = mem64[stack + frame.dst_h]
            while t0 <s t1 do
                a2 = mem64[stack + frame.dst_y]
                a2 += t0                        // target y
                a3 = mem64[stack + frame.cy0]
                if a2 <s a3 then
                    goto .pub_ny
                end
                a3 = mem64[stack + frame.cy1]
                if a2 >=s a3 then
                    goto .pub_ny
                end

                a0 = 0
                mem64[stack + frame.px] = a0
                a1 = mem64[stack + frame.dst_w]
                while a0 <s a1 do
                    // Source pixel from staging buffer
                    t0 = mem64[stack + frame.py]
                    t0 *= a1
                    t0 += a0
                    t0 <<= 2
                    a1:32 = mem32[stage_p + t0]
                    t0 := a1
                    t0 >>= 24
                    if t0 == 0 then
                        goto .pub_nx
                    end

                    a3 = mem64[stack + frame.dst_x]
                    a3 += a0                    // target x
                    t0 = mem64[stack + frame.cx0]
                    if a3 <s t0 then
                        goto .pub_nx
                    end
                    t0 = mem64[stack + frame.cx1]
                    if a3 >=s t0 then
                        goto .pub_nx
                    end

                    // Destination offset = (target_y * d_str + target_x) * 4
                    a2 = mem64[stack + frame.dst_y]
                    t0 = mem64[stack + frame.py]
                    a2 += t0
                    a2 *= d_str
                    a2 += a3
                    a2 <<= 2
                    a0:32 = mem32[d_pix + a2]
                    a2 = 255
                    invoke color.blend_linear_over
                    a4 := r0

                    a2 = mem64[stack + frame.dst_y]
                    t0 = mem64[stack + frame.py]
                    a2 += t0
                    a2 *= d_str
                    t1 = mem64[stack + frame.dst_x]
                    a3 = mem64[stack + frame.px]
                    t1 += a3
                    a2 += t1
                    a2 <<= 2
                    mem32[d_pix + a2] = a4:32

                .pub_nx:
                    a0 = mem64[stack + frame.px]
                    a0 += 1
                    mem64[stack + frame.px] = a0
                    a1 = mem64[stack + frame.dst_w]
                end
            .pub_ny:
                t0 = mem64[stack + frame.py]
                t0 += 1
                mem64[stack + frame.py] = t0
                t1 = mem64[stack + frame.dst_h]
            end

            r0 = ERR_OK
            goto .done

        .ret_err:
            t1 = mem64[stack + frame.diag]
            if t1 ~= 0 then
                mem32[t1 + Diagnostic.error_code] = r0:32
            end
        .done:
        end
        ret
    end

end
