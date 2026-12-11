// user/vex/cli/host_io.asm — Minimal Cross-Platform Host Syscall I/O Adapter for vex-tool & tests
// Zero libc, 0 bytes emitted on import, contract-proven on sysv_x64, aapcs64 & darwin_a64.

if_abi darwin_a64
    import "std/abi/darwin.asm" as dsys
    HOST_AT_FDCWD    = dsys.AT_FDCWD
    HOST_O_RDONLY    = dsys.O_RDONLY
    HOST_O_WRCREAT   = dsys.O_WRCREAT
    HOST_O_DIRECTORY = 0x100000
    HOST_O_NOFOLLOW  = 0x0100
    HOST_EINTR       = dsys.EINTR
    HOST_EIO         = 5
    HOST_ERANGE      = 34
    HOST_DT_DIR      = dsys.DT_DIR
else
    import "std/abi/linux.asm" as sys
    HOST_AT_FDCWD    = sys.AT_FDCWD
    HOST_O_RDONLY    = sys.O_RDONLY
    HOST_O_WRCREAT   = sys.O_WRCREAT
    HOST_O_DIRECTORY = sys.O_DIRECTORY
    HOST_O_NOFOLLOW  = sys.O_NOFOLLOW
    HOST_EINTR       = sys.EINTR
    HOST_EIO         = sys.EIO
    HOST_ERANGE      = sys.ERANGE
    HOST_DT_DIR      = sys.DT_DIR
end

// hydro: function write_fd(fd: u64, ptr: *const u8, len: u64): i64
contract write_fd
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.volatile_gp, abi.syscall_clobbers, flags
    stack_max 64
    stack_net 0
end

// hydro: function read_entire_file(path: *const u8, dst: *u8, cap: u64): i64
contract read_entire_file
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.volatile_gp, abi.syscall_clobbers, flags
    stack_max 96
    stack_net 0
end

// hydro: function write_entire_file(path: *const u8, src: *const u8, len: u64): i64
contract write_entire_file
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.volatile_gp, abi.syscall_clobbers, flags
    stack_max 128
    stack_net 0
end

// hydro: function write_entire_file_atomic(path: *const u8, src: *const u8, len: u64): i64
contract write_entire_file_atomic
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.volatile_gp, abi.syscall_clobbers, flags
    stack_max 768
    stack_net 0
end

// hydro: function unlink_file(path: *const u8): i64
contract unlink_file
    inputs    abi.arg0
    outputs   abi.ret0
    clobbers  abi.volatile_gp, abi.syscall_clobbers, flags
    stack_max 0
    stack_net 0
end

// Lists non-directory entry names in `dir_path` as packed NUL-terminated strings in `dst[0..ret0)`.
// Returns total bytes written (>= 0), or negative Linux errno (-ENOENT = -2, -ERANGE = -34 on overflow, etc.).
// hydro: function list_dir_entries(dir_path: *const u8, dst: *u8, cap: u64): i64
contract list_dir_entries
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   abi.ret0
    clobbers  abi.volatile_gp, abi.syscall_clobbers, flags
    stack_max 2240
    stack_net 0
end

// hydro: function clock_monotonic_ns(): u64
contract clock_monotonic_ns
    inputs    none
    outputs   abi.ret0
    clobbers  abi.volatile_gp, abi.syscall_clobbers, flags
    stack_max 64
    stack_net 0
end

contract exit_process
    inputs    abi.arg0
    outputs   none
    clobbers  abi.volatile_gp, abi.syscall_clobbers, flags
    stack_max 0
    noreturn
end

region text, align=16

    align 4
    write_fd:
        do
            let fd @ abi.s0, cur @ abi.s1, rem @ abi.s2, tot @ abi.s3
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
            let r0 @ abi.ret0, t0 @ abi.t0

            frame save abi.s0, abi.s1, abi.s2, abi.s3, align 16
                fd := a0
                cur := a1
                rem := a2
                tot := a2
                while rem ~= 0 do
                    a0 := fd
                    a1 := cur
                    a2 := rem
                    if_abi darwin_a64
                        mov x16, dsys.SYS_WRITE
                        svc 0x80
                        b.cc .wr_ok
                        neg x0, x0
                    .wr_ok:
                    elseif_arch aarch64
                        mov x8, sys.SYS_WRITE
                        svc 0
                    elseif_arch x86
                        mov eax, sys.SYS_WRITE
                        syscall
                    end
                    if r0 >s 0 then
                        cur += r0
                        rem -= r0
                    elseif r0 == 0 then
                        r0 = -HOST_EIO
                        goto .done
                    else
                        t0 = -HOST_EINTR
                        if r0 ~= t0 then
                            goto .done
                        end
                    end
                end
                r0 := tot
            .done:
            end
            ret
        end

    align 4
    read_entire_file:
        do
            let fd @ abi.s0, dst @ abi.s1, cap @ abi.s2, total @ abi.s3
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
            let r0 @ abi.ret0, t0 @ abi.t0

            frame save abi.s0, abi.s1, abi.s2, abi.s3, locals(probe: u8), align 16
                dst := a1
                cap := a2
                a1 := a0
                a0 = HOST_AT_FDCWD
                a2 = HOST_O_RDONLY
                a3 = 0
                if_abi darwin_a64
                    mov x16, dsys.SYS_OPENAT
                    svc 0x80
                    b.cc .open_ok
                    neg x0, x0
                .open_ok:
                elseif_arch aarch64
                    mov x8, sys.SYS_OPENAT
                    svc 0
                elseif_arch x86
                    mov r10, @a3
                    mov eax, sys.SYS_OPENAT
                    syscall
                end
                if r0 <s 0 then
                    r0 = -1
                    goto .done
                end
                fd := r0
                total = 0

                while total <u cap do
                    a0 := fd
                    a1 := dst
                    a1 += total
                    a2 := cap
                    a2 -= total
                    if_abi darwin_a64
                        mov x16, dsys.SYS_READ
                        svc 0x80
                        b.cc .rd_ok
                        neg x0, x0
                    .rd_ok:
                    elseif_arch aarch64
                        mov x8, sys.SYS_READ
                        svc 0
                    elseif_arch x86
                        mov eax, sys.SYS_READ
                        syscall
                    end
                    if r0 <s 0 then
                        t0 = -HOST_EINTR
                        if r0 ~= t0 then
                            goto .close_err
                        end
                    elseif r0 == 0 then
                        goto .close_ok
                    else
                        total += r0
                    end
                end

                // Buffer is full (total == cap): probe 1 extra byte to detect truncation
            .probe:
                a0 := fd
                addr_stack @a1, frame.probe
                a2 = 1
                if_abi darwin_a64
                    mov x16, dsys.SYS_READ
                    svc 0x80
                    b.cc .probe_ok
                    neg x0, x0
                .probe_ok:
                elseif_arch aarch64
                    mov x8, sys.SYS_READ
                    svc 0
                elseif_arch x86
                    mov eax, sys.SYS_READ
                    syscall
                end
                if r0 == 0 then
                    goto .close_ok
                elseif r0 >s 0 then
                    goto .close_err
                else
                    t0 = -HOST_EINTR
                    if r0 == t0 then
                        goto .probe
                    end
                    goto .close_err
                end

            .close_err:
                a0 := fd
                if_abi darwin_a64
                    mov x16, dsys.SYS_CLOSE
                    svc 0x80
                elseif_arch aarch64
                    mov x8, sys.SYS_CLOSE
                    svc 0
                elseif_arch x86
                    mov eax, sys.SYS_CLOSE
                    syscall
                end
                r0 = -1
                goto .done

            .close_ok:
                a0 := fd
                if_abi darwin_a64
                    mov x16, dsys.SYS_CLOSE
                    svc 0x80
                elseif_arch aarch64
                    mov x8, sys.SYS_CLOSE
                    svc 0
                elseif_arch x86
                    mov eax, sys.SYS_CLOSE
                    syscall
                end
                r0 := total
            .done:
            end
            ret
        end

    align 4
    write_entire_file:
        do
            let fd @ abi.s0, src @ abi.s1, slen @ abi.s2
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
            let r0 @ abi.ret0

            frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
                src := a1
                slen := a2
                a1 := a0
                a0 = HOST_AT_FDCWD
                a2 = HOST_O_WRCREAT
                a3 = 0x1A4 // 0644
                if_abi darwin_a64
                    mov x16, dsys.SYS_OPENAT
                    svc 0x80
                    b.cc .open_ok
                    neg x0, x0
                .open_ok:
                elseif_arch aarch64
                    mov x8, sys.SYS_OPENAT
                    svc 0
                elseif_arch x86
                    mov r10, @a3
                    mov eax, sys.SYS_OPENAT
                    syscall
                end
                if r0 <s 0 then
                    r0 = -1
                    goto .done
                end
                fd := r0

                a0 := fd
                a1 := src
                a2 := slen
                invoke write_fd
                src := r0

                a0 := fd
                if_abi darwin_a64
                    mov x16, dsys.SYS_CLOSE
                    svc 0x80
                elseif_arch aarch64
                    mov x8, sys.SYS_CLOSE
                    svc 0
                elseif_arch x86
                    mov eax, sys.SYS_CLOSE
                    syscall
                end
                if src <s 0 then
                    r0 = -1
                else
                    r0 = 0
                end
            .done:
            end
            ret
        end

    // Atomic sibling-tmp + fsync + rename writer (matches mkicons.py write_bytes_atomic)
    align 4
    write_entire_file_atomic:
        do
            let path @ abi.s0, src @ abi.s1, slen @ abi.s2, fd @ abi.s3, wr_res @ abi.s4
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3, a4 @ abi.arg4
            let r0 @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1

            frame save abi.lr, abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, locals(tmp_path: u8[512]), align 16
                path := a0
                src := a1
                slen := a2
                fd = -1

                // Build "<path>.tmp.<hexpid>" in tmp_path
                addr_stack @a1, frame.tmp_path
                t0 = 0
                while t0 <u 480 do
                    t1 = mem8[path + t0]
                    if t1 == 0 then
                        break
                    end
                    mem8[a1 + t0] = t1
                    t0 += 1
                end
                if t0 >=u 480 then
                    r0 = -1
                    goto .done
                end
                if t0 == 0 then
                    r0 = -1
                    goto .done
                end

                // Append ".tmp."
                t1 = '.'
                mem8[a1 + t0] = t1
                t0 += 1
                t1 = 't'
                mem8[a1 + t0] = t1
                t0 += 1
                t1 = 'm'
                mem8[a1 + t0] = t1
                t0 += 1
                t1 = 'p'
                mem8[a1 + t0] = t1
                t0 += 1
                t1 = '.'
                mem8[a1 + t0] = t1
                t0 += 1
                wr_res := t0                    // save cursor in wr_res across syscall

                if_abi darwin_a64
                    mov x16, dsys.SYS_GETPID
                    svc 0x80
                elseif_arch aarch64
                    mov x8, sys.SYS_GETPID
                    svc 0
                elseif_arch x86
                    mov eax, sys.SYS_GETPID
                    syscall
                end
                // Append 8 hex chars of pid (r0)
                addr_stack @a1, frame.tmp_path
                a2 = 8
                while a2 ~= 0 do
                    t0 := r0
                    t0 >>= 28
                    t0 &= 15
                    if t0 <u 10 then
                        t0 += 48
                    else
                        t0 += 87
                    end
                    mem8[a1 + wr_res] = t0
                    wr_res += 1
                    r0 <<= 4
                    a2 -= 1
                end
                t1 = 0
                mem8[a1 + wr_res] = t1

                // Open tmp_path for creation
                a0 = HOST_AT_FDCWD
                addr_stack @a1, frame.tmp_path
                a2 = HOST_O_WRCREAT
                a3 = 0x1A4 // 0644
                if_abi darwin_a64
                    mov x16, dsys.SYS_OPENAT
                    svc 0x80
                    b.cc .open_ok
                    neg x0, x0
                .open_ok:
                elseif_arch aarch64
                    mov x8, sys.SYS_OPENAT
                    svc 0
                elseif_arch x86
                    mov r10, @a3
                    mov eax, sys.SYS_OPENAT
                    syscall
                end
                if r0 <s 0 then
                    r0 = -1
                    goto .done
                end
                fd := r0

                // Write payload
                a0 := fd
                a1 := src
                a2 := slen
                invoke write_fd
                wr_res := r0

                if wr_res >=s 0 then
                    a0 := fd
                    if_abi darwin_a64
                        mov x16, dsys.SYS_FSYNC
                        svc 0x80
                        b.cc .fsync_ok
                        neg x0, x0
                    .fsync_ok:
                    elseif_arch aarch64
                        mov x8, sys.SYS_FSYNC
                        svc 0
                    elseif_arch x86
                        mov eax, sys.SYS_FSYNC
                        syscall
                    end
                    if r0 <s 0 then
                        wr_res := r0
                    end
                end

                a0 := fd
                if_abi darwin_a64
                    mov x16, dsys.SYS_CLOSE
                    svc 0x80
                elseif_arch aarch64
                    mov x8, sys.SYS_CLOSE
                    svc 0
                elseif_arch x86
                    mov eax, sys.SYS_CLOSE
                    syscall
                end
                if wr_res <s 0 then
                    goto .unlink_err
                end

                // Atomic replace via rename (Darwin) / renameat2 (Linux)
                addr_stack @a1, frame.tmp_path
                a3 := path
                if_abi darwin_a64
                    mov x0, @a1
                    mov x1, @a3
                    mov x16, dsys.SYS_RENAME
                    svc 0x80
                    b.cc .ren_ok
                    neg x0, x0
                .ren_ok:
                elseif_arch aarch64
                    mov x0, HOST_AT_FDCWD
                    mov x2, HOST_AT_FDCWD
                    mov x4, 0
                    mov x8, sys.SYS_RENAMEAT2
                    svc 0
                elseif_arch x86
                    mov rdi, HOST_AT_FDCWD
                    mov rdx, HOST_AT_FDCWD
                    mov r10, @a3
                    xor r8d, r8d
                    mov eax, sys.SYS_RENAMEAT2
                    syscall
                end
                if r0 <s 0 then
                    goto .unlink_err
                end

                r0 = 0
                goto .done

            .unlink_err:
                addr_stack @a1, frame.tmp_path
                if_abi darwin_a64
                    mov x0, @a1
                    mov x16, dsys.SYS_UNLINK
                    svc 0x80
                elseif_arch aarch64
                    mov x0, HOST_AT_FDCWD
                    mov x2, 0
                    mov x8, sys.SYS_UNLINKAT
                    svc 0
                elseif_arch x86
                    mov rdi, HOST_AT_FDCWD
                    xor edx, edx
                    mov eax, sys.SYS_UNLINKAT
                    syscall
                end
                r0 = -1
            .done:
            end
            ret
        end

    align 4
    unlink_file:
    if_abi darwin_a64
        mov x16, dsys.SYS_UNLINK
        svc 0x80
        b.cc .ul_ok
        neg x0, x0
    .ul_ok:
        ret
    else
        do
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
            a1 := a0
            a0 = HOST_AT_FDCWD
            a2 = 0
            sys_trap sys.SYS_UNLINKAT
            ret
        end
    end

    align 4
    list_dir_entries:
        do
            let fd @ abi.s0, dst @ abi.s1, cap @ abi.s2, out_n @ abi.s3, nread @ abi.s4, off @ abi.s5
            let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2, a3 @ abi.arg3
            let r0 @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1

            frame save abi.s0, abi.s1, abi.s2, abi.s3, abi.s4, abi.s5, locals(dbuf: u8[2048], basep: u64), align 16
                dst := a1
                cap := a2
                out_n = 0

                a1 := a0
                a0 = HOST_AT_FDCWD
                movi @a2, HOST_O_RDONLY | HOST_O_DIRECTORY
                a3 = 0
                if_abi darwin_a64
                    mov x16, dsys.SYS_OPENAT
                    svc 0x80
                    b.cc .open_ok
                    neg x0, x0
                .open_ok:
                elseif_arch aarch64
                    mov x8, sys.SYS_OPENAT
                    svc 0
                elseif_arch x86
                    mov r10, @a3
                    mov eax, sys.SYS_OPENAT
                    syscall
                end
                if r0 <s 0 then
                    goto .done
                end
                fd := r0
                t0 = 0
                mem64[stack + frame.basep] = t0

            .read_loop:
                a0 := fd
                addr_stack @a1, frame.dbuf
                a2 = 2048
                addr_stack @a3, frame.basep
                if_abi darwin_a64
                    mov x16, dsys.SYS_GETDIRENTRIES64
                    svc 0x80
                    b.cc .gd_ok
                    neg x0, x0
                .gd_ok:
                elseif_arch aarch64
                    mov x8, sys.SYS_GETDENTS64
                    svc 0
                elseif_arch x86
                    mov eax, sys.SYS_GETDENTS64
                    syscall
                end
                if r0 <s 0 then
                    t0 = -HOST_EINTR
                    if r0 == t0 then
                        goto .read_loop
                    end
                    out_n := r0
                    goto .close_err
                end
                if r0 == 0 then
                    goto .close_ok
                end
                nread := r0

                // On Darwin, normalize BSD dirent64 records in-place to linux_dirent64 layout:
                // d_reclen (+16 u16) preserved, d_type (+20 u8) -> +18, d_name (+21..+21+d_namlen) -> +19
                if_abi darwin_a64
                    add x0, sp, frame.dbuf
                    mov x1, 0
                .norm_loop:
                    cmp x1, @nread
                    b.hs .norm_done
                    sub x2, @nread, x1
                    cmp x2, 22
                    b.lo .norm_eio
                    add x3, x0, x1
                    ldrh w4, [x3, dsys.DIRENT64_OFF_RECLEN]
                    cmp x4, 22
                    b.lo .norm_eio
                    cmp x4, x2
                    b.hi .norm_eio
                    ldrh w5, [x3, dsys.DIRENT64_OFF_NAMLEN]
                    add x6, x5, 22
                    cmp x6, x4
                    b.hi .norm_eio
                    ldrb w6, [x3, dsys.DIRENT64_OFF_TYPE]
                    strb w6, [x3, 18]
                    add x6, x3, 21
                    add x7, x3, 19
                    add x2, x5, 1
                .norm_copy:
                    ldrb w9, [x6], 1
                    strb w9, [x7], 1
                    subs x2, x2, 1
                    b.ne .norm_copy
                    add x7, x3, 19
                    strb wzr, [x7, x5]
                    add x1, x1, x4
                    b .norm_loop
                .norm_eio:
                    mov @out_n, -HOST_EIO
                    b .close_err
                .norm_done:
                elseif_arch aarch64
                elseif_arch x86
                end

                off = 0
                while off <u nread do
                    addr_stack @a0, frame.dbuf
                    a0 += off
                    a1 = mem16[a0 + 16]         // d_reclen
                    if a1 <u 20 then
                        out_n = -HOST_EIO
                        goto .close_err
                    end
                    t0 := off
                    t0 += a1
                    if t0 >u nread then
                        out_n = -HOST_EIO
                        goto .close_err
                    end

                    // Skip directories (d_type == DT_DIR)
                    t0 = mem8[a0 + 18]          // d_type
                    if t0 ~= HOST_DT_DIR then
                        // Copy NUL-terminated d_name at a0 + 19 into dst + out_n
                        a2 = 19
                        while a2 <u a1 do
                            t1 = mem8[a0 + a2]
                            if out_n >=u cap then
                                out_n = -HOST_ERANGE
                                goto .close_err
                            end
                            mem8[dst + out_n] = t1
                            out_n += 1
                            if t1 == 0 then
                                break
                            end
                            a2 += 1
                        end
                    end

                    off += a1
                end
                goto .read_loop

            .close_err:
                a0 := fd
                if_abi darwin_a64
                    mov x16, dsys.SYS_CLOSE
                    svc 0x80
                elseif_arch aarch64
                    mov x8, sys.SYS_CLOSE
                    svc 0
                elseif_arch x86
                    mov eax, sys.SYS_CLOSE
                    syscall
                end
                r0 := out_n
                goto .done

            .close_ok:
                a0 := fd
                if_abi darwin_a64
                    mov x16, dsys.SYS_CLOSE
                    svc 0x80
                elseif_arch aarch64
                    mov x8, sys.SYS_CLOSE
                    svc 0
                elseif_arch x86
                    mov eax, sys.SYS_CLOSE
                    syscall
                end
                r0 := out_n
            .done:
            end
            ret
        end

    align 4
    clock_monotonic_ns:
    if_abi darwin_a64
        mrs x0, cntvct_el0
        mrs x1, cntfrq_el0
        cbz x1, .clk_zero
        udiv x2, x0, x1
        msub x3, x2, x1, x0
        movz x4, 0xca00
        movk x4, 0x3b9a, lsl 16
        mul x0, x2, x4
        mul x3, x3, x4
        udiv x3, x3, x1
        add x0, x0, x3
        ret
    .clk_zero:
        mov x0, 0
        ret
    else
        do
            let a0 @ abi.arg0, a1 @ abi.arg1
            let r0 @ abi.ret0, t0 @ abi.t0, t1 @ abi.t1

            frame locals(ts_sec: u64, ts_nsec: u64), align 16
                a0 = sys.CLOCK_MONOTONIC
                addr_stack @a1, frame.ts_sec
                sys_trap sys.SYS_CLOCK_GETTIME
                if r0 <s 0 then
                    r0 = 0
                else
                    t0 = mem64[stack + frame.ts_sec]
                    movi @t1, 1000000000
                    t0 *= t1
                    t1 = mem64[stack + frame.ts_nsec]
                    t0 += t1
                    r0 := t0
                end
            end
            ret
        end
    end

    align 4
    exit_process:
    if_abi darwin_a64
        mov x16, dsys.SYS_EXIT
        svc 0x80
    else
        do
            sys_trap sys.SYS_EXIT_GROUP
        end
    end
end
