/* Minimal x86-64 stack trampoline: calls fn() on a dedicated 2 MiB .bss stack */
.section .bss
.align 16
.globl nakedwt_big_stack
nakedwt_big_stack:
    .space 2097152
.globl nakedwt_big_stack_top
nakedwt_big_stack_top:

.section .text
.globl nakedwt_call_on_big_stack
.type nakedwt_call_on_big_stack, @function
nakedwt_call_on_big_stack:
    push %rbp
    mov  %rsp, %rbp
    lea  nakedwt_big_stack_top(%rip), %rsp
    and  $-16, %rsp
    call *%rdi
    mov  %rbp, %rsp
    pop  %rbp
    ret
