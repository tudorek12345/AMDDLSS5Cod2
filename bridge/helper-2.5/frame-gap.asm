; AMDLSS5 2.5 x64 external helper, CoD2 single player.
; Called after the existing epoch check. RBX is the new submission, R14 is
; the previous submission, R13 points to the channel and XMM14 is QPC in ms.
; Return ZF set for continuity. The caller still checks its fence-timeout flag.
EXTERN last_observation_ms:QWORD
.code
frame_gap PROC
    subsd xmm0, qword ptr [last_observation_ms]
    movsd qword ptr [last_observation_ms], xmm14
    lea rax, [r14+1]
    cmp rbx, rax
    je finished
    test r14, r14
    jz discontinuity
    cmp dword ptr [r13+100h], 4    ; explicit frame-generation pause
    jne discontinuity
    test byte ptr [r13+9ch], 3     ; frame generation or diagnostic job
    jnz discontinuity
    inc rax
    cmp rbx, rax                  ; permit exactly one omitted submission
    jne discontinuity
    comisd xmm0, qword ptr [zero_ms]
    jbe discontinuity
    comisd xmm0, qword ptr [maximum_ms]
    ja discontinuity
    xor eax, eax
    jmp finished
discontinuity:
    or eax, 1
finished:
    movaps xmm0, xmm14
    lea rax, [r14+1]
    ret
frame_gap ENDP
ALIGN 8
zero_ms REAL8 0.0
maximum_ms REAL8 100.0
END
