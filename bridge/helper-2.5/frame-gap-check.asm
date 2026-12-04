EXTERN frame_gap:PROC
.code
evaluate_gap PROC
    push rbx
    push r13
    push r14
    sub rsp, 48
    movaps xmmword ptr [rsp+32], xmm14
    mov r14, rcx
    mov rbx, rdx
    mov r13, r8
    movaps xmm14, xmm3
    movaps xmm0, xmm3
    call frame_gap
    sete al
    movzx eax, al
    movaps xmm14, xmmword ptr [rsp+32]
    add rsp, 48
    pop r14
    pop r13
    pop rbx
    ret
evaluate_gap ENDP
END
