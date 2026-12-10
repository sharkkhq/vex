// user/vex/cli/vex_ruby.asm — Native Dual-Arch Ruby OS VEX v1.1 & VPK2 Validator/Renderer Worker
// Artifact: /System/Commands/vex.exe (100% PIC, Dual-Arch sysv_x64 + aapcs64, --no-simd, --emit gex, Strict W^X)
//
// Reuses user/vex/vector.asm & user/vex/pack/vpk2.asm directly with zero duplication and zero writable BSS.
//
// Execution Modes (selected automatically by inspecting Slot 3 via SYS_HANDLE_INSPECT):
//   Mode A — Confined RPC Worker (Slot 3 == OBJ_CHANNEL_END):
//     Receives one VexRequest + 1 RO VmObj handle via SYS_CHAN_RECV + Port wait (0% idle CPU),
//     dispatches OP_VALIDATE / OP_VERIFY_VPK2 / OP_RENDER, seals rendered RGBA8/ARGB8888 output VmObj
//     permanently read-only NX (VMO_SEAL_FLAG_READ_ONLY), attenuates rights, sends VexReply, cleans up, exits 0.
//   Mode B — Interactive Shell Self-Check (Slot 3 != OBJ_CHANNEL_END, e.g. `run /System/Commands/vex.exe`):
//     Prints architecture, VEX v1.1 + VPK2 capabilities, and Slot 3..7 confinement self-audit on H_PANE_CONSOLE,
//     then exits 0.

import "l0/types.asm" as typ
import "l0/mm_types.asm" as mm
import "l0/sys_types.asm" as st
import "l0/ipc_types.asm" as ipc
import "l0/syscalls.asm" as sc
import "l0/errors.asm" as err
import "std/hash/crc32c.asm" as crc32c
import "std/compress/deflate.asm" as deflate
import "std/toml.asm" as toml
import "std/enc/codec.asm" as codec
import "std/gfx/png.asm" as png
import "std/gfx/blit.asm" as blit
import "user/lib/gfx/math.asm" as math
import "user/lib/gfx/color.asm" as color
import "user/lib/gfx/blur_shadow.asm" as effects
import "user/lib/system_calls.asm" as usys
import "user/lib/console_messages.asm" as pcon
import "user/vex/vector.asm" as vector
import "user/vex/pack/vpk2.asm" as vpk2
import "user/vex/pack/ipc_proto.asm" as proto

if_arch x86
    bits 64
end

export _start

// ---- Worker Buffer Sizing & Console Constants ----
VERIFY_SCRATCH_BYTES    = 1572864           // 1.5 MiB scratch for VPK2 verify (covers up to MAX_ENTRIES = 16384)
RENDER_SCRATCH_EXTRA    = 2097152           // 2 MiB geometry arena headroom above staging pixels
RENDER_SCRATCH_FALLBACK = 524288            // 512 KiB fallback headroom under tight Job quota
RENDER_SCRATCH_MAX      = 20971520          // 20 MiB max render scratch VmObj (16 MiB 2048x2048 staging + 4 MiB arena)

CON_WRITE_CHUNK_MAX     = 4096
CON_WRITE_MAX_RETRY     = 1024
CON_CSTR_MAX_LEN        = 4095

// ============================================================================
// Machine-Checked Contracts (Dual-Arch sysv_x64 + aapcs64, --no-simd)
// ============================================================================

contract align_up_page
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.arg0, abi.ret0, abi.t0, abi.t1, flags
    stack_max 0
    stack_net 0
end

contract close_handle_if_valid
    inputs    abi.arg0
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_max 32
    stack_net 0
end

contract unmap_and_close_vmo
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_max 96
    stack_net 0
end

contract alloc_rw_vmo
    inputs    abi.arg0
    outputs   abi.ret0, abi.ret1
    clobbers  abi.volatile_gp, flags
    stack_max 96
    stack_net 0
end

contract wait_channel_signal
    inputs    abi.arg0, abi.arg1
    outputs   abi.ret0, abi.ret1
    clobbers  abi.volatile_gp, flags
    stack_max 192
    stack_net 0
end

contract recv_request
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0, abi.ret1
    clobbers  abi.volatile_gp, flags
    stack_max 288
    stack_net 0
end

contract send_reply
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.volatile_gp, flags
    stack_max 320
    stack_net 0
end

contract send_error_reply
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_max 448
    stack_net 0
end

contract handle_validate
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_max 16384
    stack_net 0
end

contract handle_verify_vpk2
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_max 17408
    stack_net 0
end

contract handle_render
    inputs    abi.arg0, abi.arg1, abi.arg2, abi.arg3
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_max 8192
    stack_net 0
end

contract run_worker
    inputs    none
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_max 18432
    stack_net 0
end

contract write_console_all
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_max 64
    stack_net 0
end

contract write_console_cstr
    inputs    abi.arg0
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_max 96
    stack_net 0
end

contract inspect_slot_char
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.volatile_gp, flags
    stack_max 32
    stack_net 0
end

contract run_self_check
    inputs    none
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_max 224
    stack_net 0
end

// ============================================================================
// Read-Only Data (Strict W^X: SEG_RO)
// ============================================================================

region rodata, alloc, align=8
    if_arch x86
        msg_banner: byte "[vex.exe] Ruby VEX v1.1 & VPK2 engine (arch=x86_64, PIC, W^X, zero-SIMD)\n", 0
    elseif_arch aarch64
        msg_banner: byte "[vex.exe] Ruby VEX v1.1 & VPK2 engine (arch=aarch64, PIC, W^X, zero-SIMD)\n", 0
    end
    msg_caps:       byte "[vex.exe] ops: OP_VALIDATE (.vex), OP_VERIFY_VPK2 (CRC32C+deflate+VEX), OP_RENDER (linear-light)\n", 0
    msg_mode:       byte "[vex.exe] mode: interactive self-check (Slot 3 ChannelEnd enables confined RPC worker)\n", 0
    msg_audit:      byte "[vex.exe] confinement s3=? s4=? s5=? s6=? s7=?\n", 0

    align 8
    emit crc32c.rodata
    emit deflate.rodata
    emit codec.rodata
    emit png.rodata
    emit math.rodata
    emit color.rodata
    emit vector.rodata
    emit vpk2.rodata
end

// ============================================================================
// Executable Text (Strict W^X: SEG_RX)
// ============================================================================

region text, exec, align=16

    // align_up_page(arg0=bytes) -> ret0=page_aligned_bytes (minimum 4096; 0 on overflow)
    align 4
    align_up_page:
        do
            let n @ abi.arg0, r0 @ abi.ret0, t0 @ abi.t0
            if n == 0 then
                r0 = typ.PAGE_SIZE
                ret
            end
            movi @t0, typ.PAGE_MASK
            if n >u t0 then
                r0 = 0
                ret
            end
            r0 := n
            r0 += 4095
            r0 &= t0
            ret
        end

    // close_handle_if_valid(arg0=handle)
    align 4
    close_handle_if_valid:
        do
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
            if a0 == 0 then
                ret
            end
            frame save abi.lr, align 16
                a1 := a0
                a0 = sc.SYS_HANDLE_CLOSE
                a2 = 0
                a3 = 0
                a4 = 0
                a5 = 0
                invoke usys.u_syscall5
            end
            ret
        end

    // unmap_and_close_vmo(arg0=vmo_h, arg1=mapped_va, arg2=mapped_len)
    align 4
    unmap_and_close_vmo:
        do
            let vh @ abi.s0, va @ abi.s1, mlen @ abi.s2
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
            frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
                vh := a0
                va := a1
                mlen := a2
                if va ~= 0 then
                    if mlen ~= 0 then
                        a0 = sc.SYS_VM_UNMAP
                        movi @a1, pcon.H_SLOT_SELF_SPACE
                        a2 := va
                        a3 := mlen
                        a4 = 0
                        a5 = 0
                        invoke usys.u_syscall5
                    end
                end
                if vh ~= 0 then
                    a0 := vh
                    invoke close_handle_if_valid
                end
            end
            ret
        end

    // alloc_rw_vmo(arg0=aligned_bytes) -> (ret0=va, ret1=vmo_h) or (0, 0) on error
    align 4
    alloc_rw_vmo:
        do
            let sz @ abi.s0, vh @ abi.s1
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
            let r0 @ abi.ret0, r1 @ abi.ret1
            frame save abi.lr, abi.s0, abi.s1, align 16
                sz := a0
                vh = 0
                if sz == 0 then
                    r0 = 0
                    r1 = 0
                    goto .done
                end
                a0 = sc.SYS_VMOBJ_CREATE
                movi @a1, pcon.H_SLOT_SELF_JOB
                a2 := sz
                a3 = 0
                a4 = 0
                a5 = 0
                invoke usys.u_syscall5
                if r1 ~= err.OK then
                    r0 = 0
                    r1 = 0
                    goto .done
                end
                vh := r0

                movi @a0, pcon.H_SLOT_SELF_SPACE
                a1 = 0
                a2 := vh
                a3 = 0
                a4 := sz
                a5 = mm.VM_PROT_READ | mm.VM_PROT_WRITE
                invoke usys.u_sys_vm_map
                if r1 ~= err.OK then
                    a0 := vh
                    invoke close_handle_if_valid
                    r0 = 0
                    r1 = 0
                    goto .done
                end
                r1 := vh
            .done:
            end
            ret
        end

    // wait_channel_signal(arg0=channel_h, arg1=sig_mask) -> (ret0=err, ret1=ready_mask)
    // Uses a scoped 2-slot Port (0% idle CPU) so kernel credits release immediately.
    align 4
    wait_channel_signal:
        do
            let ch_h @ abi.s0, sigs @ abi.s1, port_h @ abi.s2, res_err @ abi.s3, ready_mask @ abi.s4
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
            let r0 @ abi.ret0, r1 @ abi.ret1, t0 @ abi.t0
            frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(ev: u8[ipc.PortEvent.SIZE]), align 16
                ch_h := a0
                sigs := a1
                port_h = 0
                ready_mask = 0

                a0 = sc.SYS_PORT_CREATE
                movi @a1, pcon.H_SLOT_SELF_JOB
                a2 = 2
                a3 = 0
                a4 = 0
                a5 = 0
                invoke usys.u_syscall5
                if r1 ~= err.OK then
                    res_err := r1
                    goto .done
                end
                port_h := r0

                a0 = sc.SYS_PORT_BIND
                a1 := port_h
                a2 := ch_h
                a3 := sigs
                a4 = 1
                a5 = 0
                invoke usys.u_syscall5
                if r1 ~= err.OK then
                    res_err := r1
                    goto .close_port
                end

                a0 = sc.SYS_PORT_WAIT
                a1 := port_h
                addr_stack @a2, frame.ev
                a3 = 1
                a4 = 0
                a5 = 0
                invoke usys.u_syscall5
                if r1 ~= err.OK then
                    res_err := r1
                    goto .close_port
                end

                addr_stack @t0, frame.ev
                ready_mask = mem64[t0 + ipc.PortEvent.result0]
                res_err = err.OK

            .close_port:
                if port_h ~= 0 then
                    a0 := port_h
                    invoke close_handle_if_valid
                end
            .done:
                r0 := res_err
                r1 := ready_mask
            end
            ret
        end

    // recv_request(arg0=channel_h, arg1=req_ptr, arg2=handle_out_ptr) -> (ret0=bytes|(hcnt<<32), ret1=err)
    align 4
    recv_request:
        do
            let ch_h @ abi.s0, req_p @ abi.s1, h_p @ abi.s2, ready_m @ abi.s3
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
            let r0 @ abi.ret0, r1 @ abi.ret1, t0 @ abi.t0, t1 @ abi.t1
            frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, locals(desc: u8[ipc.ChanMsgDesc.SIZE]), align 16
                ch_h := a0
                req_p := a1
                h_p := a2

            .recv_try:
                addr_stack @t0, frame.desc
                mem64[t0 + ipc.ChanMsgDesc.bytes_ptr] = req_p
                t1 = proto.VexRequest.SIZE
                mem32[t0 + ipc.ChanMsgDesc.bytes_len] = t1:32
                mem64[t0 + ipc.ChanMsgDesc.handles_ptr] = h_p
                t1 = 1
                mem32[t0 + ipc.ChanMsgDesc.handles_len] = t1:32
                t1 = 0
                mem32[t0 + ipc.ChanMsgDesc.flags] = t1:32
                mem32[t0 + ipc.ChanMsgDesc.pad] = t1:32

                a0 = sc.SYS_CHAN_RECV
                a1 := ch_h
                addr_stack @a2, frame.desc
                a3 = 0
                a4 = 0
                a5 = 0
                invoke usys.u_syscall5
                movi @t0, err.ERR_AGAIN
                if r1 ~= t0 then
                    goto .done
                end

                a0 := ch_h
                a1 = ipc.SIG_READABLE | ipc.SIG_PEER_CLOSED
                invoke wait_channel_signal
                if r0 ~= err.OK then
                    r1 := r0
                    r0 = 0
                    goto .done
                end
                ready_m := r1

                addr_stack @t0, frame.desc
                mem64[t0 + ipc.ChanMsgDesc.bytes_ptr] = req_p
                t1 = proto.VexRequest.SIZE
                mem32[t0 + ipc.ChanMsgDesc.bytes_len] = t1:32
                mem64[t0 + ipc.ChanMsgDesc.handles_ptr] = h_p
                t1 = 1
                mem32[t0 + ipc.ChanMsgDesc.handles_len] = t1:32
                t1 = 0
                mem32[t0 + ipc.ChanMsgDesc.flags] = t1:32
                mem32[t0 + ipc.ChanMsgDesc.pad] = t1:32

                a0 = sc.SYS_CHAN_RECV
                a1 := ch_h
                addr_stack @a2, frame.desc
                a3 = 0
                a4 = 0
                a5 = 0
                invoke usys.u_syscall5
                movi @t0, err.ERR_AGAIN
                if r1 == t0 then
                    t0 := ready_m
                    t0 &= ipc.SIG_PEER_CLOSED
                    if t0 ~= 0 then
                        r0 = 0
                        movi @r1, err.ERR_PEER_CLOSED
                        goto .done
                    end
                    goto .recv_try
                end
            .done:
            end
            ret
        end

    // send_reply(arg0=channel_h, arg1=reply_ptr, arg2=optional_vmo_h) -> ret0=err
    align 4
    send_reply:
        do
            let ch_h @ abi.s0, rep_p @ abi.s1, vmo_h @ abi.s2, dup_h @ abi.s3, send_err @ abi.s4
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
            let r0 @ abi.ret0, r1 @ abi.ret1, t0 @ abi.t0, t1 @ abi.t1
            frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(desc: u8[ipc.ChanMsgDesc.SIZE], grant: u8[st.HandleGrant.SIZE]), align 16
                ch_h := a0
                rep_p := a1
                vmo_h := a2
                dup_h = 0

                if vmo_h ~= 0 then
                    a0 = sc.SYS_HANDLE_DUP
                    a1 := vmo_h
                    movi @a2, typ.RIGHT_READ | typ.RIGHT_MAP | typ.RIGHT_INSPECT | typ.RIGHT_DUP | typ.RIGHT_TRANSFER
                    a3 = 0
                    a4 = 0
                    a5 = 0
                    invoke usys.u_syscall5
                    if r1 ~= err.OK then
                        r0 := r1
                        goto .done
                    end
                    dup_h := r0
                end

            .send_try:
                addr_stack @t0, frame.desc
                mem64[t0 + ipc.ChanMsgDesc.bytes_ptr] = rep_p
                t1 = proto.VexReply.SIZE
                mem32[t0 + ipc.ChanMsgDesc.bytes_len] = t1:32
                if dup_h ~= 0 then
                    addr_stack @a0, frame.grant
                    mem64[a0 + st.HandleGrant.src_handle] = dup_h
                    t1 = 0
                    mem32[a0 + st.HandleGrant.dst_slot] = t1:32
                    movi @t1, typ.RIGHT_READ | typ.RIGHT_MAP | typ.RIGHT_INSPECT | typ.RIGHT_DUP | typ.RIGHT_TRANSFER
                    mem32[a0 + st.HandleGrant.rights_mask] = t1:32
                    t1 = st.GRANT_MOVE
                    mem32[a0 + st.HandleGrant.flags] = t1:32
                    t1 = 0
                    mem32[a0 + st.HandleGrant.pad] = t1:32
                    mem64[t0 + ipc.ChanMsgDesc.handles_ptr] = a0
                    t1 = 1
                    mem32[t0 + ipc.ChanMsgDesc.handles_len] = t1:32
                else
                    t1 = 0
                    mem64[t0 + ipc.ChanMsgDesc.handles_ptr] = t1
                    mem32[t0 + ipc.ChanMsgDesc.handles_len] = t1:32
                end
                t1 = 0
                mem32[t0 + ipc.ChanMsgDesc.flags] = t1:32
                mem32[t0 + ipc.ChanMsgDesc.pad] = t1:32

                a0 = sc.SYS_CHAN_SEND
                a1 := ch_h
                addr_stack @a2, frame.desc
                a3 = 0
                a4 = 0
                a5 = 0
                invoke usys.u_syscall5
                movi @t0, err.ERR_AGAIN
                if r1 == t0 then
                    a0 := ch_h
                    a1 = ipc.SIG_WRITABLE | ipc.SIG_PEER_CLOSED
                    invoke wait_channel_signal
                    if r0 ~= err.OK then
                        send_err := r0
                        goto .fail_close_dup
                    end
                    t0 := r1
                    t0 &= ipc.SIG_PEER_CLOSED
                    if t0 ~= 0 then
                        movi @send_err, err.ERR_PEER_CLOSED
                        goto .fail_close_dup
                    end
                    goto .send_try
                end
                if r1 ~= err.OK then
                    send_err := r1
                    goto .fail_close_dup
                end
                r0 = err.OK
                goto .done

            .fail_close_dup:
                if dup_h ~= 0 then
                    a0 := dup_h
                    invoke close_handle_if_valid
                end
                r0 := send_err
            .done:
            end
            ret
        end

    // send_error_reply(arg0=channel_h, arg1=status_u32, arg2=diag_line, arg3=diag_col)
    align 4
    send_error_reply:
        do
            let ch_h @ abi.s0, st_code @ abi.s1, dline @ abi.s2, dcol @ abi.s3
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
            let t0 @ abi.t0, t1 @ abi.t1
            frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, locals(rep: u8[proto.VexReply.SIZE]), align 16
                ch_h := a0
                st_code := a1
                dline := a2
                dcol := a3

                addr_stack @a0, frame.rep
                a1 = proto.VexReply.SIZE
                invoke vpk2.zero_bytes

                addr_stack @t0, frame.rep
                movi @t1, proto.VEX_MAGIC
                mem32[t0 + proto.VexReply.magic] = t1:32
                mem32[t0 + proto.VexReply.status] = st_code:32
                mem32[t0 + proto.VexReply.diag_line] = dline:32
                mem32[t0 + proto.VexReply.diag_col] = dcol:32

                a0 := ch_h
                a1 := t0
                a2 = 0
                invoke send_reply
            end
            ret
        end

    // handle_validate(arg0=channel_h, arg1=in_va, arg2=in_len)
    align 4
    handle_validate:
        do
            let ch_h @ abi.s0, in_va @ abi.s1, in_len @ abi.s2
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
            let r0 @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
            frame save abi.lr, abi.s0, abi.s1, abi.s2, locals(diag: u8[vector.Diagnostic.SIZE], rspec: u8[vector.RenderSpec.SIZE], info: u8[vector.DocumentInfo.SIZE], rep: u8[proto.VexReply.SIZE]), align 16
                ch_h := a0
                in_va := a1
                in_len := a2

                a0 := in_va
                a1 := in_len
                addr_stack @a2, frame.diag
                invoke vector.validate
                if r0 ~= vector.ERR_OK then
                    addr_stack @t0, frame.diag
                    a2:32 = mem32[t0 + vector.Diagnostic.line]
                    a3:32 = mem32[t0 + vector.Diagnostic.column]
                    a1 := r0
                    a0 := ch_h
                    invoke send_error_reply
                    goto .done
                end

                addr_stack @a0, frame.rspec
                a1 = vector.RenderSpec.SIZE
                invoke vpk2.zero_bytes

                addr_stack @t0, frame.rspec
                mem64[t0 + vector.RenderSpec.src_ptr] = in_va
                mem64[t0 + vector.RenderSpec.src_len] = in_len
                addr_stack @t1, frame.diag
                mem64[t0 + vector.RenderSpec.out_diag] = t1

                a0 := t0
                addr_stack @a1, frame.info
                invoke vector.inspect
                if r0 ~= vector.ERR_OK then
                    addr_stack @t0, frame.diag
                    a2:32 = mem32[t0 + vector.Diagnostic.line]
                    a3:32 = mem32[t0 + vector.Diagnostic.column]
                    a1 := r0
                    a0 := ch_h
                    invoke send_error_reply
                    goto .done
                end

                addr_stack @a0, frame.rep
                a1 = proto.VexReply.SIZE
                invoke vpk2.zero_bytes

                addr_stack @a0, frame.info
                addr_stack @a1, frame.rep
                movi @t0, proto.VEX_MAGIC
                mem32[a1 + proto.VexReply.magic] = t0:32
                t0 = 0
                mem32[a1 + proto.VexReply.status] = t0:32

                // Round canvas_w_q16 and canvas_h_q16 to integer pixels
                t0 = mem64[a0 + vector.DocumentInfo.canvas_w_q16]
                movi @t1, 32768
                t0 += t1
                t0 >>= 16
                mem32[a1 + proto.VexReply.canvas_w] = t0:32

                t0 = mem64[a0 + vector.DocumentInfo.canvas_h_q16]
                movi @t1, 32768
                t0 += t1
                t0 >>= 16
                mem32[a1 + proto.VexReply.canvas_h] = t0:32

                t0:32 = mem32[a0 + vector.DocumentInfo.frame_count]
                mem32[a1 + proto.VexReply.frame_count] = t0:32
                t0:32 = mem32[a0 + vector.DocumentInfo.total_duration_ms]
                mem32[a1 + proto.VexReply.duration_ms] = t0:32

                a0 := ch_h
                a2 = 0
                invoke send_reply
            .done:
            end
            ret
        end

    // handle_verify_vpk2(arg0=channel_h, arg1=in_va, arg2=in_len)
    align 4
    handle_verify_vpk2:
        do
            let ch_h @ abi.s0, in_va @ abi.s1, in_len @ abi.s2, scr_va @ abi.s3, scr_vmo @ abi.s4
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
            let r0 @ abi.ret0, r1 @ abi.ret1, t0 @ abi.t0, t1 @ abi.t1
            frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(stats: u8[vpk2.Vpk2Stats.SIZE], rep: u8[proto.VexReply.SIZE], verr: u64), align 16
                ch_h := a0
                in_va := a1
                in_len := a2
                scr_va = 0
                scr_vmo = 0

                movi @a0, VERIFY_SCRATCH_BYTES
                invoke alloc_rw_vmo
                if r0 == 0 then
                    a0 := ch_h
                    a1 = vpk2.ERR_SCRATCH_TOO_SMALL
                    a2 = 0
                    a3 = 0
                    invoke send_error_reply
                    goto .done
                end
                scr_va := r0
                scr_vmo := r1

                a0 := in_va
                a1 := in_len
                a2 := scr_va
                movi @a3, VERIFY_SCRATCH_BYTES
                addr_stack @a4, frame.stats
                invoke vpk2.verify_vpk2
                mem64[stack + frame.verr] = r0

                // Release scratch VmObj immediately
                a0 := scr_vmo
                a1 := scr_va
                movi @a2, VERIFY_SCRATCH_BYTES
                invoke unmap_and_close_vmo

                t0 = mem64[stack + frame.verr]
                if t0 ~= vpk2.OK then
                    addr_stack @t1, frame.stats
                    a0 := ch_h
                    a1 := t0
                    a2:32 = mem32[t1 + vpk2.Vpk2Stats.diag_line]
                    a3:32 = mem32[t1 + vpk2.Vpk2Stats.diag_col]
                    invoke send_error_reply
                    goto .done
                end

                addr_stack @a0, frame.rep
                a1 = proto.VexReply.SIZE
                invoke vpk2.zero_bytes

                addr_stack @a0, frame.stats
                addr_stack @a1, frame.rep
                movi @t0, proto.VEX_MAGIC
                mem32[a1 + proto.VexReply.magic] = t0:32
                t0 = vpk2.OK
                mem32[a1 + proto.VexReply.status] = t0:32
                t0:32 = mem32[a0 + vpk2.Vpk2Stats.entry_count]
                mem32[a1 + proto.VexReply.entry_count] = t0:32
                t0:32 = mem32[a0 + vpk2.Vpk2Stats.unique_payloads]
                mem32[a1 + proto.VexReply.unique_payloads] = t0:32
                t0:32 = mem32[a0 + vpk2.Vpk2Stats.crc32c]
                mem32[a1 + proto.VexReply.crc32c] = t0:32

                a0 := ch_h
                a2 = 0
                invoke send_reply
            .done:
            end
            ret
        end

    // handle_render(arg0=channel_h, arg1=req_ptr, arg2=in_va, arg3=in_len)
    align 4
    handle_render:
        do
            let ch_h @ abi.s0, req_p @ abi.s1, in_va @ abi.s2, in_len @ abi.s3, out_bytes @ abi.s4
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
            let r0 @ abi.ret0, r1 @ abi.ret1, t0 @ abi.t0, t1 @ abi.t1
            frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(surf: u8[blit.BlitSurface.SIZE], rspec: u8[vector.RenderSpec.SIZE], diag: u8[vector.Diagnostic.SIZE], rep: u8[proto.VexReply.SIZE], width: u64, height: u64, out_aln: u64, out_vmo: u64, out_va: u64, scr_sz: u64, scr_vmo: u64, scr_va: u64, rerr: u64), align 16
                ch_h := a0
                req_p := a1
                in_va := a2
                in_len := a3
                t0 = 0
                mem64[stack + frame.out_vmo] = t0
                mem64[stack + frame.out_va] = t0
                mem64[stack + frame.scr_vmo] = t0
                mem64[stack + frame.scr_va] = t0

                // Validate target dimensions & pixel budget
                t0:32 = mem32[req_p + proto.VexRequest.width]
                t1:32 = mem32[req_p + proto.VexRequest.height]
                if t0 == 0 then
                    a0 := ch_h
                    a1 = vector.ERR_RANGE
                    a2 = 0
                    a3 = 0
                    invoke send_error_reply
                    goto .done
                end
                if t1 == 0 then
                    a0 := ch_h
                    a1 = vector.ERR_RANGE
                    a2 = 0
                    a3 = 0
                    invoke send_error_reply
                    goto .done
                end
                movi @a0, proto.MAX_RENDER_DIM
                if t0 >u a0 then
                    a0 := ch_h
                    a1 = vector.ERR_LIMIT
                    a2 = 0
                    a3 = 0
                    invoke send_error_reply
                    goto .done
                end
                if t1 >u a0 then
                    a0 := ch_h
                    a1 = vector.ERR_LIMIT
                    a2 = 0
                    a3 = 0
                    invoke send_error_reply
                    goto .done
                end
                mem64[stack + frame.width] = t0
                mem64[stack + frame.height] = t1

                out_bytes := t0
                out_bytes *= t1
                movi @a0, proto.MAX_RENDER_PIXELS
                if out_bytes >u a0 then
                    a0 := ch_h
                    a1 = vector.ERR_LIMIT
                    a2 = 0
                    a3 = 0
                    invoke send_error_reply
                    goto .done
                end
                out_bytes <<= 2                 // width * height * 4 bytes

                // Allocate zero-initialized pixel output VmObj
                a0 := out_bytes
                invoke align_up_page
                if r0 == 0 then
                    a0 := ch_h
                    a1 = vector.ERR_OUT_OF_MEMORY
                    a2 = 0
                    a3 = 0
                    invoke send_error_reply
                    goto .done
                end
                mem64[stack + frame.out_aln] = r0
                a0 := r0
                invoke alloc_rw_vmo
                if r0 == 0 then
                    a0 := ch_h
                    a1 = vector.ERR_OUT_OF_MEMORY
                    a2 = 0
                    a3 = 0
                    invoke send_error_reply
                    goto .done
                end
                mem64[stack + frame.out_va] = r0
                mem64[stack + frame.out_vmo] = r1

                // Allocate render scratch VmObj: min(align_up(out_bytes + 2 MiB), 20 MiB),
                // falling back to align_up(out_bytes + 512 KiB) only when strictly smaller than primary
                a0 := out_bytes
                movi @t0, RENDER_SCRATCH_EXTRA
                a0 += t0
                invoke align_up_page
                movi @t0, RENDER_SCRATCH_MAX
                if r0 == 0 then
                    r0 := t0
                elseif r0 >u t0 then
                    r0 := t0
                end
                mem64[stack + frame.scr_sz] = r0
                a0 := r0
                invoke alloc_rw_vmo
                if r0 == 0 then
                    a0 := out_bytes
                    movi @t0, RENDER_SCRATCH_FALLBACK
                    a0 += t0
                    invoke align_up_page
                    if r0 ~= 0 then
                        t0 = mem64[stack + frame.scr_sz]
                        if r0 <u t0 then
                            mem64[stack + frame.scr_sz] = r0
                            a0 := r0
                            invoke alloc_rw_vmo
                        else
                            r0 = 0
                        end
                    end
                end
                if r0 == 0 then
                    a0 = mem64[stack + frame.out_vmo]
                    a1 = mem64[stack + frame.out_va]
                    a2 = mem64[stack + frame.out_aln]
                    invoke unmap_and_close_vmo
                    a0 := ch_h
                    a1 = vector.ERR_OUT_OF_MEMORY
                    a2 = 0
                    a3 = 0
                    invoke send_error_reply
                    goto .done
                end
                mem64[stack + frame.scr_va] = r0
                mem64[stack + frame.scr_vmo] = r1

                // Populate BlitSurface and RenderSpec
                addr_stack @t0, frame.surf
                t1 = mem64[stack + frame.out_va]
                mem64[t0 + blit.BlitSurface.pixels] = t1
                t1 = mem64[stack + frame.width]
                mem32[t0 + blit.BlitSurface.width] = t1:32
                mem32[t0 + blit.BlitSurface.stride_px] = t1:32
                mem32[t0 + blit.BlitSurface.clip_x1] = t1:32
                t1 = mem64[stack + frame.height]
                mem32[t0 + blit.BlitSurface.height] = t1:32
                mem32[t0 + blit.BlitSurface.clip_y1] = t1:32
                t1 = 0
                mem32[t0 + blit.BlitSurface._pad] = t1:32
                mem32[t0 + blit.BlitSurface.clip_x0] = t1:32
                mem32[t0 + blit.BlitSurface.clip_y0] = t1:32

                addr_stack @t0, frame.rspec
                mem64[t0 + vector.RenderSpec.src_ptr] = in_va
                mem64[t0 + vector.RenderSpec.src_len] = in_len
                t1 = mem64[stack + frame.scr_va]
                mem64[t0 + vector.RenderSpec.scratch_ptr] = t1
                t1 = mem64[stack + frame.scr_sz]
                mem64[t0 + vector.RenderSpec.scratch_len] = t1
                t1 = 0
                mem32[t0 + vector.RenderSpec.dst_x] = t1:32
                mem32[t0 + vector.RenderSpec.dst_y] = t1:32
                t1 = mem64[stack + frame.width]
                mem32[t0 + vector.RenderSpec.dst_width] = t1:32
                t1 = mem64[stack + frame.height]
                mem32[t0 + vector.RenderSpec.dst_height] = t1:32
                t1:32 = mem32[req_p + proto.VexRequest.tint_argb]
                mem32[t0 + vector.RenderSpec.tint_argb] = t1:32
                t1 = mem16[req_p + proto.VexRequest.flags]
                mem32[t0 + vector.RenderSpec.flags] = t1:32
                addr_stack @t1, frame.diag
                mem64[t0 + vector.RenderSpec.out_diag] = t1

                addr_stack @a0, frame.surf
                addr_stack @a1, frame.rspec
                a2:32 = mem32[req_p + proto.VexRequest.time_ms]
                a3:32 = mem32[req_p + proto.VexRequest.frame_idx]
                invoke vector.render_at
                mem64[stack + frame.rerr] = r0

                // Immediately release render scratch VmObj
                a0 = mem64[stack + frame.scr_vmo]
                a1 = mem64[stack + frame.scr_va]
                a2 = mem64[stack + frame.scr_sz]
                invoke unmap_and_close_vmo

                t0 = mem64[stack + frame.rerr]
                if t0 ~= vector.ERR_OK then
                    a0 = mem64[stack + frame.out_vmo]
                    a1 = mem64[stack + frame.out_va]
                    a2 = mem64[stack + frame.out_aln]
                    invoke unmap_and_close_vmo
                    addr_stack @t1, frame.diag
                    a0 := ch_h
                    a1 = mem64[stack + frame.rerr]
                    a2:32 = mem32[t1 + vector.Diagnostic.line]
                    a3:32 = mem32[t1 + vector.Diagnostic.column]
                    invoke send_error_reply
                    goto .done
                end

                // Unmap our RW mapping of out_vmo, then permanently seal immutable RO NX
                a0 = sc.SYS_VM_UNMAP
                movi @a1, pcon.H_SLOT_SELF_SPACE
                a2 = mem64[stack + frame.out_va]
                a3 = mem64[stack + frame.out_aln]
                a4 = 0
                a5 = 0
                invoke usys.u_syscall5

                a0 = sc.SYS_VMOBJ_SEAL_EXEC
                a1 = mem64[stack + frame.out_vmo]
                a2 = mm.VMO_SEAL_FLAG_READ_ONLY
                a3 = 0
                a4 = 0
                a5 = 0
                invoke usys.u_syscall5
                if r1 ~= err.OK then
                    a0 = mem64[stack + frame.out_vmo]
                    invoke close_handle_if_valid
                    a0 := ch_h
                    a1 = vector.ERR_OUT_OF_MEMORY
                    a2 = 0
                    a3 = 0
                    invoke send_error_reply
                    goto .done
                end

                // Build VexReply and attach sealed RO NX out_vmo
                addr_stack @a0, frame.rep
                a1 = proto.VexReply.SIZE
                invoke vpk2.zero_bytes

                addr_stack @t0, frame.rep
                movi @t1, proto.VEX_MAGIC
                mem32[t0 + proto.VexReply.magic] = t1:32
                t1 = 0
                mem32[t0 + proto.VexReply.status] = t1:32
                mem64[t0 + proto.VexReply.out_len] = out_bytes
                t1 = mem64[stack + frame.width]
                mem32[t0 + proto.VexReply.width] = t1:32
                t1 = mem64[stack + frame.height]
                mem32[t0 + proto.VexReply.height] = t1:32

                a0 := ch_h
                a1 := t0
                a2 = mem64[stack + frame.out_vmo]
                invoke send_reply

                a0 = mem64[stack + frame.out_vmo]
                invoke close_handle_if_valid
            .done:
            end
            ret
        end

    // run_worker() — Mode A: Confined single-shot RPC worker on HANDLE_VEX_CTL (Slot 3)
    align 4
    run_worker:
        do
            let ch_h @ abi.s0, rx_hcnt @ abi.s1, op @ abi.s2, in_len @ abi.s3, err_code @ abi.s4
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
            let r0 @ abi.ret0, r1 @ abi.ret1, t0 @ abi.t0, t1 @ abi.t1
            frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(req: u8[proto.VexRequest.SIZE], rx_h: u64, in_va: u64, in_aln: u64), align 16
                movi @ch_h, proto.HANDLE_VEX_CTL
                t0 = 0
                mem64[stack + frame.rx_h] = t0
                mem64[stack + frame.in_va] = t0
                mem64[stack + frame.in_aln] = t0

                a0 := ch_h
                addr_stack @a1, frame.req
                addr_stack @a2, frame.rx_h
                invoke recv_request
                if r1 ~= err.OK then
                    movi @t0, err.ERR_PEER_CLOSED
                    if r1 == t0 then
                        goto .cleanup
                    end
                    a0 := ch_h
                    a1 = vpk2.ERR_INVALID_ARG
                    a2 = 0
                    a3 = 0
                    invoke send_error_reply
                    goto .cleanup
                end

                t0 := r0
                movi @t1, 0xffffffff
                t0 &= t1
                rx_hcnt := r0
                rx_hcnt >>= 32

                if t0 ~= proto.VexRequest.SIZE then
                    err_code = vpk2.ERR_INVALID_ARG
                    goto .reply_err
                end
                if rx_hcnt ~= 1 then
                    err_code = vpk2.ERR_INVALID_ARG
                    goto .reply_err
                end

                addr_stack @t0, frame.req
                t1:32 = mem32[t0 + proto.VexRequest.magic]
                movi @a0, proto.VEX_MAGIC
                if t1 ~= a0 then
                    err_code = vpk2.ERR_BAD_MAGIC
                    goto .reply_err
                end

                t1:32 = mem32[t0 + proto.VexRequest.reserved0]
                if t1 ~= 0 then
                    err_code = vpk2.ERR_INVALID_ARG
                    goto .reply_err
                end
                t1 = mem64[t0 + proto.VexRequest.reserved1]
                if t1 ~= 0 then
                    err_code = vpk2.ERR_INVALID_ARG
                    goto .reply_err
                end

                op = mem16[t0 + proto.VexRequest.op]
                in_len = mem64[t0 + proto.VexRequest.in_len]
                if in_len == 0 then
                    err_code = vpk2.ERR_TRUNCATED
                    goto .reply_err
                end
                movi @a0, proto.MAX_INPUT_BYTES
                if in_len >u a0 then
                    err_code = vpk2.ERR_LIMIT
                    goto .reply_err
                end

                // Per-opcode flags and input size bounds
                a0 = mem16[t0 + proto.VexRequest.flags]
                if op == proto.OP_VALIDATE then
                    if a0 ~= 0 then
                        err_code = vpk2.ERR_INVALID_ARG
                        goto .reply_err
                    end
                    movi @a1, proto.MAX_VEX_BYTES
                    if in_len >u a1 then
                        err_code = vpk2.ERR_LIMIT
                        goto .reply_err
                    end
                elseif op == proto.OP_VERIFY_VPK2 then
                    if a0 ~= 0 then
                        err_code = vpk2.ERR_INVALID_ARG
                        goto .reply_err
                    end
                    if in_len <u vpk2.VPK2_HEADER_SIZE then
                        err_code = vpk2.ERR_TRUNCATED
                        goto .reply_err
                    end
                elseif op == proto.OP_RENDER then
                    t1 = ~(vector.RENDER_STRETCH | vector.RENDER_DEFLATE)
                    t1 &= a0
                    if t1 ~= 0 then
                        err_code = vpk2.ERR_INVALID_ARG
                        goto .reply_err
                    end
                    movi @a1, proto.MAX_VEX_BYTES
                    if in_len >u a1 then
                        err_code = vpk2.ERR_LIMIT
                        goto .reply_err
                    end
                else
                    err_code = vpk2.ERR_INVALID_ARG
                    goto .reply_err
                end

                // Map attached input VmObj strictly read-only
                a0 := in_len
                invoke align_up_page
                if r0 == 0 then
                    err_code = vpk2.ERR_INVALID_ARG
                    goto .reply_err
                end
                mem64[stack + frame.in_aln] = r0

                a4 := r0
                movi @a0, pcon.H_SLOT_SELF_SPACE
                a1 = 0
                a2 = mem64[stack + frame.rx_h]
                a3 = 0
                a5 = mm.VM_PROT_READ
                invoke usys.u_sys_vm_map
                if r1 ~= err.OK then
                    movi @t0, err.ERR_RANGE
                    if r1 == t0 then
                        err_code = vpk2.ERR_TRUNCATED
                    else
                        err_code = vpk2.ERR_INVALID_ARG
                    end
                    goto .reply_err
                end
                mem64[stack + frame.in_va] = r0

                if op == proto.OP_VALIDATE then
                    a0 := ch_h
                    a1 = mem64[stack + frame.in_va]
                    a2 := in_len
                    invoke handle_validate
                elseif op == proto.OP_VERIFY_VPK2 then
                    a0 := ch_h
                    a1 = mem64[stack + frame.in_va]
                    a2 := in_len
                    invoke handle_verify_vpk2
                else
                    a0 := ch_h
                    addr_stack @a1, frame.req
                    a2 = mem64[stack + frame.in_va]
                    a3 := in_len
                    invoke handle_render
                end
                goto .cleanup

            .reply_err:
                a0 := ch_h
                a1 := err_code
                a2 = 0
                a3 = 0
                invoke send_error_reply

            .cleanup:
                a0 = mem64[stack + frame.rx_h]
                a1 = mem64[stack + frame.in_va]
                a2 = mem64[stack + frame.in_aln]
                invoke unmap_and_close_vmo
            end
            ret
        end

    // ========================================================================
    // Mode B: Interactive Shell Self-Check (Zero-SIMD Console Output + Audit)
    // ========================================================================

    align 4
    write_console_all:
        do
            let ptr @ abi.s0, rem @ abi.s1, retries @ abi.s2, chunk @ abi.s3
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
            let r0 @ abi.ret0, r1 @ abi.ret1, t0 @ abi.t0
            frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, align 16
                ptr := a0
                rem := a1
                retries = 0
                while rem ~= 0 do
                    chunk := rem
                    movi @t0, CON_WRITE_CHUNK_MAX
                    if chunk >u t0 then
                        chunk := t0
                    end
                    a0 = sc.SYS_STREAM_WRITE
                    movi @a1, pcon.H_PANE_CONSOLE
                    a2 := ptr
                    a3 := chunk
                    a4 = 0
                    a5 = 0
                    invoke usys.u_syscall5
                    if r1 == err.OK then
                        if r0 == 0 then
                            break
                        end
                        ptr += r0
                        rem -= r0
                        retries = 0
                    else
                        movi @t0, err.ERR_AGAIN
                        if r1 == t0 then
                            retries += 1
                            movi @t0, CON_WRITE_MAX_RETRY
                            if retries >u t0 then
                                break
                            end
                            a0 = sc.SYS_THREAD_YIELD
                            a1 = 0
                            a2 = 0
                            a3 = 0
                            a4 = 0
                            a5 = 0
                            invoke usys.u_syscall5
                        else
                            break
                        end
                    end
                end
            end
            ret
        end

    align 4
    write_console_cstr:
        do
            let s @ abi.s0
            let a0 @ abi.arg0, a1 @ abi.arg1, t0 @ abi.t0, t1 @ abi.t1
            frame save abi.lr, abi.s0, align 16
                s := a0
                a1 = 0
                movi @t1, CON_CSTR_MAX_LEN
                while a1 <u t1 do
                    t0 = mem8[s + a1]
                    if t0 == 0 then
                        break
                    end
                    a1 += 1
                end
                if a1 ~= 0 then
                    a0 := s
                    invoke write_console_all
                end
            end
            ret
        end

    align 4
    inspect_slot_char:
        do
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
            let r0 @ abi.ret0, r1 @ abi.ret1, t0 @ abi.t0
            frame save abi.lr, align 16
                a1 := a0
                movi @t0, 1 << 16
                a1 |= t0
                a0 = sc.SYS_HANDLE_INSPECT
                a2 = 0
                a3 = 0
                a4 = 0
                a5 = 0
                invoke usys.u_syscall5
                if r1 ~= err.OK then
                    r0 = '-'
                else
                    r0 &= 0xffff
                    if r0 == typ.OBJ_BYTE_STREAM then
                        r0 = 'S'
                    elseif r0 == typ.OBJ_CHANNEL_END then
                        r0 = 'C'
                    elseif r0 == typ.OBJ_VMOBJ then
                        r0 = 'V'
                    elseif r0 == typ.OBJ_PORT then
                        r0 = 'P'
                    elseif r0 == typ.OBJ_DIR then
                        r0 = 'D'
                    elseif r0 == typ.OBJ_FILE then
                        r0 = 'F'
                    else
                        r0 = '?'
                    end
                end
            end
            ret
        end

    align 4
    run_self_check:
        do
            let i @ abi.s0, n @ abi.s1
            let a0 @ abi.arg0, a1 @ abi.arg1
            let r0 @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1
            frame save abi.lr, abi.s0, abi.s1, locals(audit_buf: u8[64]), align 16
                addr @a0, msg_banner
                invoke write_console_cstr
                addr @a0, msg_caps
                invoke write_console_cstr
                addr @a0, msg_mode
                invoke write_console_cstr

                // Copy "[vex.exe] confinement s3=? s4=? s5=? s6=? s7=?\n"
                // '?' offsets are 25, 30, 35, 40, 45 (= 25 + i * 5)
                addr @t0, msg_audit
                addr_stack @t1, frame.audit_buf
                n = 0
                while n <u 63 do
                    a0 = mem8[t0 + n]
                    mem8[t1 + n] = a0
                    if a0 == 0 then
                        break
                    end
                    n += 1
                end

                i = 0
                while i <u 5 do
                    a0 := i
                    a0 += 3
                    invoke inspect_slot_char
                    t0 := i
                    t1 = 5
                    t0 *= t1
                    t0 += 25
                    addr_stack @t1, frame.audit_buf
                    mem8[t1 + t0] = r0
                    i += 1
                end

                addr_stack @a0, frame.audit_buf
                a1 := n
                invoke write_console_all
            end
            ret
        end

    // ========================================================================
    // Entry Point (_start)
    // ========================================================================

    align 4
    _start:
        do
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4, a5 @ abi.arg5
            let r0 @ abi.ret0, r1 @ abi.ret1

            a0 = sc.SYS_HANDLE_INSPECT
            movi @a1, proto.HANDLE_VEX_CTL
            a2 = 0
            a3 = 0
            a4 = 0
            a5 = 0
            invoke usys.u_syscall5
            if r1 == err.OK then
                r0 &= 0xffff
                if r0 == typ.OBJ_CHANNEL_END then
                    invoke run_worker
                    goto .exit_ok
                end
            end

            invoke run_self_check

        .exit_ok:
            a0 = sc.SYS_PROC_EXIT
            a1 = 0
            a2 = 0
            a3 = 0
            a4 = 0
            a5 = 0
            invoke usys.u_syscall5
        .spin:
            a0 = sc.SYS_THREAD_YIELD
            a1 = 0
            a2 = 0
            a3 = 0
            a4 = 0
            a5 = 0
            invoke usys.u_syscall5
            goto .spin
        end

    // Emit shared runtime, VEX v1.1 engine & VPK2 library (zero duplication)
    emit usys.text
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
end
