/*============================================================================
 * NakedWT Hardware AES-NI Acceleration (x86-64, SysV ABI, Zero OS/Libc)
 * License: Apache-2.0
 *
 *   int  nakedwt_has_aesni(void);
 *   void nakedwt_aes_ecb_block(const uint8_t *rk, unsigned nr,
 *                              const uint8_t *in, uint8_t *out);
 *   void nakedwt_gcm_ctr(const uint8_t *rk, unsigned nr,
 *                        uint8_t *j0, const uint8_t *in,
 *                        uint8_t *out, uint64_t len);
 *
 * Uses unaligned movdqu so Ada Byte_Array slices never fault (#GP).
 * Caller-saved XMM0..XMM2 only; preserves all callee-saved registers.
 *============================================================================*/
    .text

    .global nakedwt_has_aesni
    .type   nakedwt_has_aesni, @function
nakedwt_has_aesni:
    pushq   %rbx
    movl    $1, %eax
    cpuid
    popq    %rbx
    /* CPUID.01H:ECX.AES [bit 25] */
    btl     $25, %ecx
    setc    %al
    movzbl  %al, %eax
    ret
    .size   nakedwt_has_aesni, .-nakedwt_has_aesni

    .global nakedwt_aes_ecb_block
    .type   nakedwt_aes_ecb_block, @function
    /* rdi = rk, esi = nr (10 or 14), rdx = in (16B), rcx = out (16B) */
nakedwt_aes_ecb_block:
    movdqu  (%rdx), %xmm0
    movdqu  (%rdi), %xmm1
    pxor    %xmm1, %xmm0
    leaq    16(%rdi), %rax
    subl    $1, %esi
.Laes_ecb_loop:
    movdqu  (%rax), %xmm1
    aesenc  %xmm1, %xmm0
    addq    $16, %rax
    decl    %esi
    jnz     .Laes_ecb_loop
    movdqu  (%rax), %xmm1
    aesenclast %xmm1, %xmm0
    movdqu  %xmm0, (%rcx)
    ret
    .size   nakedwt_aes_ecb_block, .-nakedwt_aes_ecb_block

    .global nakedwt_gcm_ctr
    .type   nakedwt_gcm_ctr, @function
    /* rdi = rk, esi = nr, rdx = j0 (16B, updated in-place),
     * rcx = in, r8 = out, r9 = len (bytes) */
nakedwt_gcm_ctr:
    testq   %r9, %r9
    jz      .Lgcm_done
.Lgcm_block:
    /* Inc32(CB) in big-endian bytes 12..15 */
    movl    12(%rdx), %eax
    bswapl  %eax
    incl    %eax
    bswapl  %eax
    movl    %eax, 12(%rdx)
    movdqu  (%rdx), %xmm0

    /* AES-ECB(rk, nr, CB) -> xmm0 */
    movdqu  (%rdi), %xmm1
    pxor    %xmm1, %xmm0
    leaq    16(%rdi), %rax
    movl    %esi, %r10d
    subl    $1, %r10d
.Lgcm_round:
    movdqu  (%rax), %xmm1
    aesenc  %xmm1, %xmm0
    addq    $16, %rax
    decl    %r10d
    jnz     .Lgcm_round
    movdqu  (%rax), %xmm1
    aesenclast %xmm1, %xmm0

    cmpq    $16, %r9
    jb      .Lgcm_tail
    movdqu  (%rcx), %xmm1
    pxor    %xmm1, %xmm0
    movdqu  %xmm0, (%r8)
    addq    $16, %rcx
    addq    $16, %r8
    subq    $16, %r9
    jnz     .Lgcm_block
    jmp     .Lgcm_done
.Lgcm_tail:
    subq    $16, %rsp
    movdqu  %xmm0, (%rsp)
    xorq    %r11, %r11
.Lgcm_tail_loop:
    movb    (%rcx, %r11, 1), %al
    xorb    (%rsp, %r11, 1), %al
    movb    %al, (%r8, %r11, 1)
    incq    %r11
    cmpq    %r9, %r11
    jb      .Lgcm_tail_loop
    addq    $16, %rsp
.Lgcm_done:
    ret
    .size   nakedwt_gcm_ctr, .-nakedwt_gcm_ctr
