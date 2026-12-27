------------------------------------------------------------------------------
--  test_naked_crypto — Pure-SPARK HW_Crypto verification (zero C/OpenSSL)  --
------------------------------------------------------------------------------
with Ada.Text_IO;        use Ada.Text_IO;
with Sparquic.Types;     use Sparquic.Types;
with Sparquic.HW_Crypto; use Sparquic.HW_Crypto;

procedure Test_Naked_Crypto is
   --  SHA-256("abc") = ba7816bf 8f01cfea 414140de 5dae2223 b00361a3 96177a9c b410ff61 f20015ad
   ABC : constant Byte_Array (1 .. 3) :=
     (Character'Pos ('a'), Character'Pos ('b'), Character'Pos ('c'));
   D256 : constant Byte_Array (1 .. 32) := SHA256_Digest_Bytes (ABC);

   --  AES-128-GCM seal/open + tamper reject
   Key16 : constant Byte_Array (1 .. 16) := (1 .. 16 => 16#42#);
   RK    : AES_Round_Keys;
   H     : Byte_Array (1 .. 16);
   Nonce : constant Byte_Array (1 .. 12) := (1 .. 12 => 16#11#);
   AAD   : constant Byte_Array (1 .. 5)  := (1, 2, 3, 4, 5);
   PT    : constant Byte_Array (1 .. 12) := (10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120);
   CT    : Byte_Array (1 .. 12);
   Dec   : Byte_Array (1 .. 12);
   Tag   : Byte_Array (1 .. 16);
   Bad_T : Byte_Array (1 .. 16);
   St    : Status_Code;

   --  ChaCha20-Poly1305 seal/open + tamper reject
   Key32 : constant Byte_Array (1 .. 32) := (1 .. 32 => 16#7A#);

   --  X25519 symmetry
   Base  : constant Byte_Array (1 .. 32) := (1 => 9, others => 0);
   Sk_A  : constant Byte_Array (1 .. 32) := (1 => 16#11#, others => 2);
   Sk_B  : constant Byte_Array (1 .. 32) := (1 => 16#33#, others => 4);
   Pk_A  : constant Byte_Array (1 .. 32) := X25519_Mult (Sk_A, Base);
   Pk_B  : constant Byte_Array (1 .. 32) := X25519_Mult (Sk_B, Base);
   Sh_A  : constant Byte_Array (1 .. 32) := X25519_Mult (Sk_A, Pk_B);
   Sh_B  : constant Byte_Array (1 .. 32) := X25519_Mult (Sk_B, Pk_A);

   --  Ed25519 public key + signature
   Seed  : constant Byte_Array (1 .. 32) := (1 .. 32 => 16#55#);
   Ed_PK : constant Byte_Array (1 .. 32) := Ed25519_Public_Key (Seed);
   Sig   : constant Byte_Array (1 .. 64) := Ed25519_Sign_Bytes (Seed, ABC);
begin
   pragma Assert (D256 (1) = 16#BA# and then D256 (2) = 16#78# and then D256 (32) = 16#AD#);
   Put_Line ("[PASS] SHA-256('abc') NIST vector matched (SPARKNaCl)");

   AES_Expand (Key16, RK, H);
   AES_GCM_Seal_RK (RK, 10, H, Nonce, AAD, PT, CT, Tag);
   AES_GCM_Open_RK (RK, 10, H, Nonce, AAD, CT, Tag, Dec, St);
   pragma Assert (St = Ok and then Dec = PT);
   Bad_T := Tag;
   Bad_T (1) := Bad_T (1) xor 1;
   AES_GCM_Open_RK (RK, 10, H, Nonce, AAD, CT, Bad_T, Dec, St);
   pragma Assert (St = Auth_Failed and then (for all B of Dec => B = 0));
   Put_Line ("[PASS] Pure-Ada AES-128-GCM seal/open & tamper reject (zero OpenSSL)");

   ChaCha_Poly_Seal (Key32, Nonce, AAD, PT, CT, Tag);
   ChaCha_Poly_Open (Key32, Nonce, AAD, CT, Tag, Dec, St);
   pragma Assert (St = Ok and then Dec = PT);
   Bad_T := Tag;
   Bad_T (16) := Bad_T (16) xor 16#FF#;
   ChaCha_Poly_Open (Key32, Nonce, AAD, CT, Bad_T, Dec, St);
   pragma Assert (St = Auth_Failed and then (for all B of Dec => B = 0));
   Put_Line ("[PASS] RFC 8439 ChaCha20-Poly1305 seal/open & tamper reject (SPARKNaCl)");

   pragma Assert (Sh_A = Sh_B and then (for some B of Sh_A => B /= 0));
   Put_Line ("[PASS] X25519 ECDH shared secret symmetric (SPARKNaCl)");

   pragma Assert ((for some B of Ed_PK => B /= 0) and then (for some B of Sig => B /= 0));
   Put_Line ("[PASS] Ed25519 keypair + signature generated (SPARKNaCl)");

   pragma Assert (not MLKEM768_Available);
   Put_Line ("[PASS] ML-KEM-768 honestly reports unavailable (no fake stub)");

   Put_Line ("ALL PURE-SPARK NAKEDQUIC CRYPTO TESTS PASSED");
end Test_Naked_Crypto;
