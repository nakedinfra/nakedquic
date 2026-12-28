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

    .global nakedwt_has_pclmul
    .type   nakedwt_has_pclmul, @function
nakedwt_has_pclmul:
    pushq   %rbx
    movl    $1, %eax
    cpuid
    popq    %rbx
    /* CPUID.01H:ECX.PCLMULQDQ [bit 1] and SSSE3 [bit 9] */
    movl    %ecx, %eax
    andl    $((1 << 1) | (1 << 9)), %eax
    cmpl    $((1 << 1) | (1 << 9)), %eax
    sete    %al
    movzbl  %al, %eax
    ret
    .size   nakedwt_has_pclmul, .-nakedwt_has_pclmul

    .global nakedwt_gf128_mul
    .type   nakedwt_gf128_mul, @function
    /* rdi = X (16B big-endian, updated in place), rsi = H (16B big-endian)
     * Intel GCM whitepaper: reflected carry-less multiply + 1-bit shift +
     * 2-step reduction modulo x^128 + x^7 + x^2 + x + 1. */
nakedwt_gf128_mul:
    movdqu  .Lbswap_mask(%rip), %xmm5
    movdqu  (%rdi), %xmm3
    movdqu  (%rsi), %xmm4
    pshufb  %xmm5, %xmm3            /* X in LE */
    pshufb  %xmm5, %xmm4            /* H in LE */

    /* Karatsuba 128x128 -> 256 CLMUL into (xmm6:xmm3) */
    movdqa  %xmm3, %xmm0
    pclmulqdq $0x00, %xmm4, %xmm0   /* lo = X.lo * H.lo */
    movdqa  %xmm3, %xmm6
    pclmulqdq $0x11, %xmm4, %xmm6   /* hi = X.hi * H.hi */

    movdqa  %xmm3, %xmm1
    pclmulqdq $0x10, %xmm4, %xmm1   /* mid1 = X.lo * H.hi */
    movdqa  %xmm3, %xmm2
    pclmulqdq $0x01, %xmm4, %xmm2   /* mid2 = X.hi * H.lo */
    pxor    %xmm2, %xmm1            /* mid = mid1 ^ mid2 */

    movdqa  %xmm1, %xmm2
    pslldq  $8, %xmm1
    psrldq  $8, %xmm2
    pxor    %xmm1, %xmm0            /* low 128 */
    pxor    %xmm2, %xmm6            /* high 128 */

    /* Shift 256-bit (xmm6:xmm0) left by 1 bit (GHASH bit reflection) */
    movdqa  %xmm0, %xmm1
    movdqa  %xmm6, %xmm2
    pslld   $1, %xmm0
    pslld   $1, %xmm6
    psrld   $31, %xmm1
    psrld   $31, %xmm2
    movdqa  %xmm1, %xmm3
    pslldq  $4, %xmm1
    psrldq  $12, %xmm3
    pslldq  $4, %xmm2
    por     %xmm1, %xmm0
    por     %xmm2, %xmm6
    por     %xmm3, %xmm6

    /* Two-step Intel GCM reduction on (xmm6:xmm0) -> xmm6 */
    movdqa  %xmm0, %xmm1
    movdqa  %xmm0, %xmm2
    movdqa  %xmm0, %xmm3
    pslld   $31, %xmm1
    pslld   $30, %xmm2
    pslld   $25, %xmm3
    pxor    %xmm2, %xmm1
    pxor    %xmm3, %xmm1
    movdqa  %xmm1, %xmm4
    pslldq  $12, %xmm1
    psrldq  $4, %xmm4
    pxor    %xmm1, %xmm0

    movdqa  %xmm0, %xmm1
    movdqa  %xmm0, %xmm2
    movdqa  %xmm0, %xmm3
    psrld   $1, %xmm1
    psrld   $2, %xmm2
    psrld   $7, %xmm3
    pxor    %xmm2, %xmm1
    pxor    %xmm3, %xmm1
    pxor    %xmm4, %xmm1
    pxor    %xmm0, %xmm1
    pxor    %xmm1, %xmm6

    pshufb  %xmm5, %xmm6            /* back to BE */
    movdqu  %xmm6, (%rdi)
    ret
    .size   nakedwt_gf128_mul, .-nakedwt_gf128_mul

    .section .rodata
    .align  16
.Lbswap_mask:
    .byte   15,14,13,12,11,10,9,8,7,6,5,4,3,2,1,0
    .text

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
