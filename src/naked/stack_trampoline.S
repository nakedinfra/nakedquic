/* Per-core x86-64 stack trampolines: 8 cores x 2 MiB = 16 MiB .bss stacks */
.section .bss
.align 16
.globl nakedwt_big_stacks
nakedwt_big_stacks:
    .space 8 * 2097152
.globl nakedwt_big_stack_top
nakedwt_big_stack_top:

.section .text
.globl nakedwt_call_on_big_stack
.type nakedwt_call_on_big_stack, @function
nakedwt_call_on_big_stack:
    xor  %esi, %esi
    jmp  nakedwt_call_on_core_stack

/* void nakedwt_call_on_core_stack(void (*fn)(void), unsigned long core_id) */
.globl nakedwt_call_on_core_stack
.type nakedwt_call_on_core_stack, @function
nakedwt_call_on_core_stack:
    push %rbp
    mov  %rsp, %rbp
    and  $7, %rsi
    inc  %rsi                  /* stack top is end of slot (core_id + 1) * 2 MiB */
    shl  $21, %rsi
    lea  nakedwt_big_stacks(%rip), %rax
    add  %rsi, %rax
    and  $-16, %rax
    mov  %rax, %rsp
    call *%rdi
    mov  %rbp, %rsp
    pop  %rbp
    ret

/* int nc_custom_ss_slot(void): returns 0..7 when RSP is inside nakedwt_big_stacks, else -1 */
.globl nc_custom_ss_slot
.type nc_custom_ss_slot, @function
nc_custom_ss_slot:
    lea  nakedwt_big_stacks(%rip), %rax
    mov  %rsp, %rcx
    sub  %rax, %rcx
    jb   1f
    cmp  $(8 * 2097152), %rcx
    jae  1f
    shr  $21, %rcx
    mov  %ecx, %eax
    ret
1:
    mov  $-1, %eax
    ret
