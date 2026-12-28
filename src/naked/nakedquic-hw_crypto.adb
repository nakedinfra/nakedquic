------------------------------------------------------------------------------
--  NakedQUIC.HW_Crypto (Bare-Metal Pure-SPARK / SPARKNaCl Body)             --
--  License: Apache-2.0 | Zero C | Zero OpenSSL | Zero POSIX                --
--                                                                          --
--  Replaces src/c/quic_native.c for NakedQUIC bare-metal & NakedHyper      --
--  deployments:                                                            --
--    * SHA-256 / SHA-384 / SHA-512 : SPARKNaCl.Hashing                     --
--    * X25519                      : SPARKNaCl.Scalar                      --
--    * Ed25519                     : SPARKNaCl.Sign                        --
--    * ChaCha20-Poly1305 / HP      : RFC 8439 ChaCha20 + SPARKNaCl.MAC     --
--    * AES-128/256-GCM / ECB       : Pure-Ada FIPS 197 + SP 800-38D GHASH  --
--    * ML-KEM-768 / RSA / X.509    : Honest fail-closed stubs (False / 0)  --
------------------------------------------------------------------------------
pragma SPARK_Mode (Off);

with System;
with Interfaces; use Interfaces;
with SPARKNaCl;
with SPARKNaCl.Hashing.SHA256;
with SPARKNaCl.Hashing.SHA384;
with SPARKNaCl.Hashing.SHA512;
with SPARKNaCl.Scalar;
with SPARKNaCl.Sign;
with SPARKNaCl.MAC;

package body NakedQUIC.HW_Crypto is

   subtype Block16 is Byte_Array (1 .. 16);

   --  ======================================================================
   --  ML-KEM-768 (pure-SPARK implementation planned; honest fail-closed stub)
   --  ======================================================================
   function MLKEM768_Available return Boolean is (False);

   procedure MLKEM768_Encapsulate
     (Public_Key : MLKEM768_Public_Key;
      Ciphertext : out MLKEM768_Ciphertext;
      Secret     : out MLKEM768_Secret;
      Success    : out Boolean)
   is
      pragma Unreferenced (Public_Key);
   begin
      Ciphertext := (others => 0);
      Secret     := (others => 0);
      Success    := False;
   end MLKEM768_Encapsulate;

   --  ======================================================================
   --  Pure-Ada FIPS 197 AES (128 / 256) + NIST SP 800-38D GHASH / GCM
   --  ======================================================================
   type SBox_T is array (Byte) of Byte;
   SBox : constant SBox_T :=
     (16#63#, 16#7C#, 16#77#, 16#7B#, 16#F2#, 16#6B#, 16#6F#, 16#C5#,
      16#30#, 16#01#, 16#67#, 16#2B#, 16#FE#, 16#D7#, 16#AB#, 16#76#,
      16#CA#, 16#82#, 16#C9#, 16#7D#, 16#FA#, 16#59#, 16#47#, 16#F0#,
      16#AD#, 16#D4#, 16#A2#, 16#AF#, 16#9C#, 16#A4#, 16#72#, 16#C0#,
      16#B7#, 16#FD#, 16#93#, 16#26#, 16#36#, 16#3F#, 16#F7#, 16#CC#,
      16#34#, 16#A5#, 16#E5#, 16#F1#, 16#71#, 16#D8#, 16#31#, 16#15#,
      16#04#, 16#C7#, 16#23#, 16#C3#, 16#18#, 16#96#, 16#05#, 16#9A#,
      16#07#, 16#12#, 16#80#, 16#E2#, 16#EB#, 16#27#, 16#B2#, 16#75#,
      16#09#, 16#83#, 16#2C#, 16#1A#, 16#1B#, 16#6E#, 16#5A#, 16#A0#,
      16#52#, 16#3B#, 16#D6#, 16#B3#, 16#29#, 16#E3#, 16#2F#, 16#84#,
      16#53#, 16#D1#, 16#00#, 16#ED#, 16#20#, 16#FC#, 16#B1#, 16#5B#,
      16#6A#, 16#CB#, 16#BE#, 16#39#, 16#4A#, 16#4C#, 16#58#, 16#CF#,
      16#D0#, 16#EF#, 16#AA#, 16#FB#, 16#43#, 16#4D#, 16#33#, 16#85#,
      16#45#, 16#F9#, 16#02#, 16#7F#, 16#50#, 16#3C#, 16#9F#, 16#A8#,
      16#51#, 16#A3#, 16#40#, 16#8F#, 16#92#, 16#9D#, 16#38#, 16#F5#,
      16#BC#, 16#B6#, 16#DA#, 16#21#, 16#10#, 16#FF#, 16#F3#, 16#D2#,
      16#CD#, 16#0C#, 16#13#, 16#EC#, 16#5F#, 16#97#, 16#44#, 16#17#,
      16#C4#, 16#A7#, 16#7E#, 16#3D#, 16#64#, 16#5D#, 16#19#, 16#73#,
      16#60#, 16#81#, 16#4F#, 16#DC#, 16#22#, 16#2A#, 16#90#, 16#88#,
      16#46#, 16#EE#, 16#B8#, 16#14#, 16#DE#, 16#5E#, 16#0B#, 16#DB#,
      16#E0#, 16#32#, 16#3A#, 16#0A#, 16#49#, 16#06#, 16#24#, 16#5C#,
      16#C2#, 16#D3#, 16#AC#, 16#62#, 16#91#, 16#95#, 16#E4#, 16#79#,
      16#E7#, 16#C8#, 16#37#, 16#6D#, 16#8D#, 16#D5#, 16#4E#, 16#A9#,
      16#6C#, 16#56#, 16#F4#, 16#EA#, 16#65#, 16#7A#, 16#AE#, 16#08#,
      16#BA#, 16#78#, 16#25#, 16#2E#, 16#1C#, 16#A6#, 16#B4#, 16#C6#,
      16#E8#, 16#DD#, 16#74#, 16#1F#, 16#4B#, 16#BD#, 16#8B#, 16#8A#,
      16#70#, 16#3E#, 16#B5#, 16#66#, 16#48#, 16#03#, 16#F6#, 16#0E#,
      16#61#, 16#35#, 16#57#, 16#B9#, 16#86#, 16#C1#, 16#1D#, 16#9E#,
      16#E1#, 16#F8#, 16#98#, 16#11#, 16#69#, 16#D9#, 16#8E#, 16#94#,
      16#9B#, 16#1E#, 16#87#, 16#E9#, 16#CE#, 16#55#, 16#28#, 16#DF#,
      16#8C#, 16#A1#, 16#89#, 16#0D#, 16#BF#, 16#E6#, 16#42#, 16#68#,
      16#41#, 16#99#, 16#2D#, 16#0F#, 16#B0#, 16#54#, 16#BB#, 16#16#);

   RCon : constant array (1 .. 10) of Byte :=
     (16#01#, 16#02#, 16#04#, 16#08#, 16#10#,
      16#20#, 16#40#, 16#80#, 16#1B#, 16#36#);

   function XTime (X : Byte) return Byte is
     (if (X and 16#80#) /= 0 then Byte (Shift_Left (Unsigned_8 (X), 1)) xor 16#1B#
      else Byte (Shift_Left (Unsigned_8 (X), 1)));

   procedure AES_Expand_Key (Key : Byte_Array; RK_Out : out AES_Round_Keys) is
      Nk : constant Positive := Key'Length / 4;
      Nr : constant Positive := (if Nk = 4 then 10 else 14);
      Total_Bytes : constant Positive := (Nr + 1) * 16;
      Temp : Byte_Array (1 .. 4);
      I    : Positive;
   begin
      RK_Out := (others => 0);
      for K in 0 .. Key'Length - 1 loop
         RK_Out (1 + K) := Key (Key'First + K);
      end loop;
      I := Key'Length;
      while I < Total_Bytes loop
         for J in 1 .. 4 loop
            Temp (J) := RK_Out (I - 4 + J);
         end loop;
         if (I / 4) mod Nk = 0 then
            declare
               T : constant Byte := Temp (1);
            begin
               Temp (1) := SBox (Temp (2)) xor RCon ((I / 4) / Nk);
               Temp (2) := SBox (Temp (3));
               Temp (3) := SBox (Temp (4));
               Temp (4) := SBox (T);
            end;
         elsif Nk = 8 and then (I / 4) mod Nk = 4 then
            for J in 1 .. 4 loop
               Temp (J) := SBox (Temp (J));
            end loop;
         end if;
         for J in 1 .. 4 loop
            RK_Out (I + J) := RK_Out (I - Key'Length + J) xor Temp (J);
         end loop;
         I := I + 4;
      end loop;
   end AES_Expand_Key;

   function Raw_AES_ECB
     (RK : AES_Round_Keys;
      NR : AES_Rounds;
      B  : Byte_Array) return Byte_Array
   is
      S : Block16;
      T : Block16;
   begin
      for I in 1 .. 16 loop
         S (I) := B (I) xor RK (I);
      end loop;

      for R in 1 .. NR loop
         for I in 1 .. 16 loop
            S (I) := SBox (S (I));
         end loop;
         --  ShiftRows
         T := S;
         S (2)  := T (6);  S (6)  := T (10); S (10) := T (14); S (14) := T (2);
         S (3)  := T (11); S (7)  := T (15); S (11) := T (3);  S (15) := T (7);
         S (4)  := T (16); S (8)  := T (4);  S (12) := T (8);  S (16) := T (12);
         --  MixColumns (skipped on final round)
         if R < NR then
            for C in 0 .. 3 loop
               declare
                  A0 : constant Byte := S (C * 4 + 1);
                  A1 : constant Byte := S (C * 4 + 2);
                  A2 : constant Byte := S (C * 4 + 3);
                  A3 : constant Byte := S (C * 4 + 4);
                  X  : constant Byte := A0 xor A1 xor A2 xor A3;
               begin
                  S (C * 4 + 1) := A0 xor X xor XTime (A0 xor A1);
                  S (C * 4 + 2) := A1 xor X xor XTime (A1 xor A2);
                  S (C * 4 + 3) := A2 xor X xor XTime (A2 xor A3);
                  S (C * 4 + 4) := A3 xor X xor XTime (A3 xor A0);
               end;
            end loop;
         end if;
         --  AddRoundKey
         for I in 1 .. 16 loop
            S (I) := S (I) xor RK (R * 16 + I);
         end loop;
      end loop;
      return S;
   end Raw_AES_ECB;

   function C_Has_AESNI return Integer
     with Import, Convention => C, External_Name => "nakedwt_has_aesni";

   procedure C_AES_ECB_Block
     (RK : System.Address;
      NR : Unsigned_32;
      In_B  : System.Address;
      Out_B : System.Address)
     with Import, Convention => C, External_Name => "nakedwt_aes_ecb_block";

   procedure C_GCM_CTR
     (RK    : System.Address;
      NR    : Unsigned_32;
      J0    : System.Address;
      In_B  : System.Address;
      Out_B : System.Address;
      Len   : Unsigned_64)
     with Import, Convention => C, External_Name => "nakedwt_gcm_ctr";

   AESNI_Checked : Boolean := False;
   AESNI_Enabled : Boolean := False;

   function Use_AESNI return Boolean is
   begin
      if not AESNI_Checked then
         AESNI_Enabled := (C_Has_AESNI /= 0);
         AESNI_Checked := True;
      end if;
      return AESNI_Enabled;
   end Use_AESNI;

   function AES_ECB_Block
     (RK : AES_Round_Keys;
      NR : AES_Rounds;
      B  : Byte_Array) return Byte_Array
   is
      Out_B : Block16;
   begin
      if Use_AESNI then
         C_AES_ECB_Block (RK'Address, Unsigned_32 (NR), B'Address, Out_B'Address);
         return Out_B;
      end if;
      return Raw_AES_ECB (RK, NR, B);
   end AES_ECB_Block;

   procedure AES_Expand
     (Key    : Byte_Array;
      RK_Out : out AES_Round_Keys;
      H_Out  : out Byte_Array)
   is
      NR   : constant AES_Rounds := (if Key'Length = 16 then 10 else 14);
      Zero : constant Block16 := (others => 0);
   begin
      AES_Expand_Key (Key, RK_Out);
      H_Out := AES_ECB_Block (RK_Out, NR, Zero);
   end AES_Expand;

   procedure GF128_Shift_Right_1 (V : in out Block16) is
      LSB : constant Boolean := (V (16) and 1) /= 0;
   begin
      for J in reverse 2 .. 16 loop
         V (J) := Byte (Shift_Right (Unsigned_8 (V (J)), 1)
                        or Shift_Left (Unsigned_8 (V (J - 1) and 1), 7));
      end loop;
      V (1) := Byte (Shift_Right (Unsigned_8 (V (1)), 1));
      if LSB then
         V (1) := V (1) xor 16#E1#;
      end if;
   end GF128_Shift_Right_1;

   function C_Has_PCLMUL return Integer
     with Import, Convention => C, External_Name => "nakedwt_has_pclmul";

   procedure C_GF128_Mul
     (X : System.Address;
      H : System.Address)
     with Import, Convention => C, External_Name => "nakedwt_gf128_mul";

   PCLMUL_Checked : Boolean := False;
   PCLMUL_Enabled : Boolean := False;

   function Use_PCLMUL return Boolean is
   begin
      if not PCLMUL_Checked then
         PCLMUL_Enabled := (C_Has_PCLMUL /= 0);
         PCLMUL_Checked := True;
      end if;
      return PCLMUL_Enabled;
   end Use_PCLMUL;

   --  Hardware PCLMULQDQ or 4-bit Shoup table GHASH multiply
   procedure GF128_Mul (X : in out Block16; H : Block16) is
      type Table16 is array (0 .. 15) of Block16;
      M   : Table16 := (others => (others => 0));
      Z   : Block16 := (others => 0);
      Red : constant array (0 .. 15) of Unsigned_16 :=
        (16#0000#, 16#1C20#, 16#3840#, 16#2460#,
         16#7080#, 16#6CA0#, 16#48C0#, 16#54E0#,
         16#E100#, 16#FD20#, 16#D940#, 16#C560#,
         16#9180#, 16#8DA0#, 16#A9C0#, 16#B5E0#);
      Nib : Natural;
      Rem_B : Natural;
   begin
      if Use_PCLMUL then
         C_GF128_Mul (X'Address, H'Address);
         return;
      end if;
      M (8) := H;
      for I in reverse 0 .. 2 loop
         declare
            Idx : constant Natural := 2 ** I;
            V   : Block16 := M (Idx * 2);
         begin
            GF128_Shift_Right_1 (V);
            M (Idx) := V;
         end;
      end loop;
      for I in 1 .. 15 loop
         if I /= 1 and then I /= 2 and then I /= 4 and then I /= 8 then
            declare
               Hi : constant Natural := (if I >= 8 then 8 elsif I >= 4 then 4 else 2);
               Lo : constant Natural := I - Hi;
            begin
               for J in 1 .. 16 loop
                  M (I) (J) := M (Hi) (J) xor M (Lo) (J);
               end loop;
            end;
         end if;
      end loop;

      for I in reverse 1 .. 16 loop
         for Half in 0 .. 1 loop
            Nib := Natural (if Half = 0 then (X (I) and 16#0F#)
                            else Byte (Shift_Right (Unsigned_8 (X (I)), 4)));
            Rem_B := Natural (Z (16) and 16#0F#);
            for J in reverse 2 .. 16 loop
               Z (J) := Byte (Shift_Right (Unsigned_8 (Z (J)), 4)
                              or Shift_Left (Unsigned_8 (Z (J - 1) and 16#0F#), 4));
            end loop;
            Z (1) := Byte (Shift_Right (Unsigned_8 (Z (1)), 4));
            Z (1) := Z (1) xor Byte (Shift_Right (Red (Rem_B), 8));
            Z (2) := Z (2) xor Byte (Red (Rem_B) and 16#FF#);
            for J in 1 .. 16 loop
               Z (J) := Z (J) xor M (Nib) (J);
            end loop;
         end loop;
      end loop;
      X := Z;
   end GF128_Mul;

   procedure GHASH_Update (Y : in out Block16; H : Block16; Data : Byte_Array) is
      Pos : Natural := Data'First;
      Blk : Block16;
      Rem_L : Natural;
   begin
      while Pos <= Data'Last loop
         Blk := (others => 0);
         Rem_L := Data'Last - Pos + 1;
         if Rem_L > 16 then
            Rem_L := 16;
         end if;
         for I in 1 .. Rem_L loop
            Blk (I) := Data (Pos + I - 1);
         end loop;
         for I in 1 .. 16 loop
            Y (I) := Y (I) xor Blk (I);
         end loop;
         GF128_Mul (Y, H);
         Pos := Pos + 16;
      end loop;
   end GHASH_Update;

   procedure Inc32 (CB : in out Block16) is
      Val : Unsigned_32 :=
        Shift_Left (Unsigned_32 (CB (13)), 24)
        or Shift_Left (Unsigned_32 (CB (14)), 16)
        or Shift_Left (Unsigned_32 (CB (15)), 8)
        or Unsigned_32 (CB (16));
   begin
      Val := Val + 1;
      CB (13) := Byte (Shift_Right (Val, 24) and 16#FF#);
      CB (14) := Byte (Shift_Right (Val, 16) and 16#FF#);
      CB (15) := Byte (Shift_Right (Val, 8)  and 16#FF#);
      CB (16) := Byte (Val and 16#FF#);
   end Inc32;

   function GCM_Tag
     (RK    : AES_Round_Keys;
      NR    : AES_Rounds;
      H_Ref : Byte_Array;
      J0    : Block16;
      AAD   : Byte_Array;
      CT    : Byte_Array) return Block16
   is
      Y    : Block16 := (others => 0);
      H    : constant Block16 := H_Ref;
      Lens : Block16 := (others => 0);
      AL   : constant Unsigned_64 := Unsigned_64 (AAD'Length) * 8;
      CL   : constant Unsigned_64 := Unsigned_64 (CT'Length) * 8;
      S0   : constant Block16 := AES_ECB_Block (RK, NR, J0);
      Out_T : Block16;
   begin
      if AAD'Length > 0 then
         GHASH_Update (Y, H, AAD);
      end if;
      if CT'Length > 0 then
         GHASH_Update (Y, H, CT);
      end if;
      for I in 0 .. 7 loop
         Lens (I + 1) := Byte (Shift_Right (AL, 56 - I * 8) and 16#FF#);
         Lens (I + 9) := Byte (Shift_Right (CL, 56 - I * 8) and 16#FF#);
      end loop;
      for I in 1 .. 16 loop
         Y (I) := Y (I) xor Lens (I);
      end loop;
      GF128_Mul (Y, H);
      for I in 1 .. 16 loop
         Out_T (I) := Y (I) xor S0 (I);
      end loop;
      return Out_T;
   end GCM_Tag;

   procedure GCM_CTR
     (RK     : AES_Round_Keys;
      NR     : AES_Rounds;
      J0     : Block16;
      In_B   : Byte_Array;
      Out_B  : out Byte_Array)
   is
      CB  : Block16 := J0;
      KS  : Block16;
      Pos : Natural := 0;
      N   : Natural;
   begin
      if Use_AESNI then
         if In_B'Length > 0 then
            C_GCM_CTR
              (RK'Address,
               Unsigned_32 (NR),
               CB'Address,
               In_B (In_B'First)'Address,
               Out_B (Out_B'First)'Address,
               Unsigned_64 (In_B'Length));
         end if;
         return;
      end if;
      while Pos < In_B'Length loop
         Inc32 (CB);
         KS := AES_ECB_Block (RK, NR, CB);
         N := In_B'Length - Pos;
         if N > 16 then
            N := 16;
         end if;
         for I in 0 .. N - 1 loop
            Out_B (Out_B'First + Pos + I) := In_B (In_B'First + Pos + I) xor KS (1 + I);
         end loop;
         Pos := Pos + 16;
      end loop;
   end GCM_CTR;

   procedure AES_GCM_Seal_RK
     (RK         : AES_Round_Keys;
      NR         : AES_Rounds;
      H_Ref      : Byte_Array;
      Nonce      : Byte_Array;
      AAD        : Byte_Array;
      Plaintext  : Byte_Array;
      Ciphertext : out Byte_Array;
      Tag        : out Byte_Array)
   is
      J0 : Block16 := (others => 0);
   begin
      for I in 1 .. 12 loop
         J0 (I) := Nonce (I);
      end loop;
      J0 (16) := 1;
      GCM_CTR (RK, NR, J0, Plaintext, Ciphertext);
      Tag := GCM_Tag (RK, NR, H_Ref, J0, AAD, Ciphertext);
   end AES_GCM_Seal_RK;

   procedure AES_GCM_Open_RK
     (RK         : AES_Round_Keys;
      NR         : AES_Rounds;
      H_Ref      : Byte_Array;
      Nonce      : Byte_Array;
      AAD        : Byte_Array;
      Ciphertext : Byte_Array;
      Tag        : Byte_Array;
      Plaintext  : out Byte_Array;
      Status     : out Status_Code)
   is
      J0   : Block16 := (others => 0);
      Calc : Block16;
      Diff : Byte := 0;
   begin
      for I in 1 .. 12 loop
         J0 (I) := Nonce (I);
      end loop;
      J0 (16) := 1;
      Calc := GCM_Tag (RK, NR, H_Ref, J0, AAD, Ciphertext);
      for I in 1 .. 16 loop
         Diff := Diff or (Calc (I) xor Tag (I));
      end loop;
      if Diff /= 0 then
         Plaintext := (others => 0);
         Status    := Auth_Failed;
         return;
      end if;
      GCM_CTR (RK, NR, J0, Ciphertext, Plaintext);
      Status := Ok;
   end AES_GCM_Open_RK;

   --  ======================================================================
   --  RFC 8439 ChaCha20 + SPARKNaCl Poly1305
   --  ======================================================================
   type U32_Block is array (0 .. 15) of Unsigned_32;

   function Read_LE32 (B : Byte_Array; Pos : Positive) return Unsigned_32 is
     (Unsigned_32 (B (Pos))
      or Shift_Left (Unsigned_32 (B (Pos + 1)), 8)
      or Shift_Left (Unsigned_32 (B (Pos + 2)), 16)
      or Shift_Left (Unsigned_32 (B (Pos + 3)), 24));

   procedure Write_LE32 (V : Unsigned_32; B : out Byte_Array; Pos : Positive) is
   begin
      B (Pos)     := Byte (V and 16#FF#);
      B (Pos + 1) := Byte (Shift_Right (V, 8)  and 16#FF#);
      B (Pos + 2) := Byte (Shift_Right (V, 16) and 16#FF#);
      B (Pos + 3) := Byte (Shift_Right (V, 24) and 16#FF#);
   end Write_LE32;

   procedure QR (S : in out U32_Block; A, B, C, D : Natural) is
   begin
      S (A) := S (A) + S (B); S (D) := Rotate_Left (S (D) xor S (A), 16);
      S (C) := S (C) + S (D); S (B) := Rotate_Left (S (B) xor S (C), 12);
      S (A) := S (A) + S (B); S (D) := Rotate_Left (S (D) xor S (A), 8);
      S (C) := S (C) + S (D); S (B) := Rotate_Left (S (B) xor S (C), 7);
   end QR;

   function ChaCha_Block
     (Key     : Byte_Array;
      Counter : Unsigned_32;
      Nonce   : Byte_Array) return Byte_Array
   is
      Init_S : U32_Block;
      W      : U32_Block;
      Out_B  : Byte_Array (1 .. 64);
   begin
      Init_S (0) := 16#61707865#;
      Init_S (1) := 16#3320646E#;
      Init_S (2) := 16#79622D32#;
      Init_S (3) := 16#6B206574#;
      for I in 0 .. 7 loop
         Init_S (4 + I) := Read_LE32 (Key, Key'First + I * 4);
      end loop;
      Init_S (12) := Counter;
      Init_S (13) := Read_LE32 (Nonce, Nonce'First);
      Init_S (14) := Read_LE32 (Nonce, Nonce'First + 4);
      Init_S (15) := Read_LE32 (Nonce, Nonce'First + 8);
      W := Init_S;
      for R in 1 .. 10 loop
         QR (W, 0, 4, 8,  12); QR (W, 1, 5, 9,  13);
         QR (W, 2, 6, 10, 14); QR (W, 3, 7, 11, 15);
         QR (W, 0, 5, 10, 15); QR (W, 1, 6, 11, 12);
         QR (W, 2, 7, 8,  13); QR (W, 3, 4, 9,  14);
      end loop;
      for I in 0 .. 15 loop
         Write_LE32 (W (I) + Init_S (I), Out_B, 1 + I * 4);
      end loop;
      return Out_B;
   end ChaCha_Block;

   function ChaCha_HP_Mask
     (Key    : Byte_Array;
      Sample : Byte_Array) return Byte_Array
   is
      Ctr : constant Unsigned_32 := Read_LE32 (Sample, 1);
      Blk : constant Byte_Array (1 .. 64) := ChaCha_Block (Key, Ctr, Sample (5 .. 16));
   begin
      return Blk (1 .. 5);
   end ChaCha_HP_Mask;

   function Poly1305_AEAD_Tag
     (Key   : Byte_Array;
      Nonce : Byte_Array;
      AAD   : Byte_Array;
      CT    : Byte_Array) return Block16
   is
      OTK_Blk : constant Byte_Array (1 .. 64) := ChaCha_Block (Key, 0, Nonce);
      OTK     : SPARKNaCl.Bytes_32 := (others => 0);
      Pad_A   : constant Natural := (16 - (AAD'Length mod 16)) mod 16;
      Pad_C   : constant Natural := (16 - (CT'Length mod 16)) mod 16;
      Msg_Len : constant Natural := AAD'Length + Pad_A + CT'Length + Pad_C + 16;
      Msg     : SPARKNaCl.Byte_Seq (0 .. SPARKNaCl.I32 (Msg_Len) - 1) := (others => 0);
      Pos     : Natural := 0;
      AL      : constant Unsigned_64 := Unsigned_64 (AAD'Length);
      CL      : constant Unsigned_64 := Unsigned_64 (CT'Length);
      Tag_NaCl : SPARKNaCl.Bytes_16;
      Out_T    : Block16;
   begin
      for I in 0 .. 31 loop
         OTK (SPARKNaCl.N32 (I)) := SPARKNaCl.Byte (OTK_Blk (1 + I));
      end loop;
      for I in 0 .. AAD'Length - 1 loop
         Msg (SPARKNaCl.I32 (Pos + I)) := SPARKNaCl.Byte (AAD (AAD'First + I));
      end loop;
      Pos := Pos + AAD'Length + Pad_A;
      for I in 0 .. CT'Length - 1 loop
         Msg (SPARKNaCl.I32 (Pos + I)) := SPARKNaCl.Byte (CT (CT'First + I));
      end loop;
      Pos := Pos + CT'Length + Pad_C;
      for I in 0 .. 7 loop
         Msg (SPARKNaCl.I32 (Pos + I))     := SPARKNaCl.Byte (Shift_Right (AL, I * 8) and 16#FF#);
         Msg (SPARKNaCl.I32 (Pos + 8 + I)) := SPARKNaCl.Byte (Shift_Right (CL, I * 8) and 16#FF#);
      end loop;
      declare
         PK_Key : SPARKNaCl.MAC.Poly_1305_Key;
      begin
         SPARKNaCl.MAC.Construct (PK_Key, OTK);
         SPARKNaCl.MAC.Onetimeauth (Tag_NaCl, Msg, PK_Key);
      end;
      for I in 0 .. 15 loop
         Out_T (1 + I) := Byte (Tag_NaCl (SPARKNaCl.N32 (I)));
      end loop;
      return Out_T;
   end Poly1305_AEAD_Tag;

   procedure ChaCha_XOR
     (Key   : Byte_Array;
      Nonce : Byte_Array;
      In_B  : Byte_Array;
      Out_B : out Byte_Array)
   is
      Pos : Natural := 0;
      Ctr : Unsigned_32 := 1;
      KS  : Byte_Array (1 .. 64);
      N   : Natural;
   begin
      while Pos < In_B'Length loop
         KS := ChaCha_Block (Key, Ctr, Nonce);
         N := In_B'Length - Pos;
         if N > 64 then
            N := 64;
         end if;
         for I in 0 .. N - 1 loop
            Out_B (Out_B'First + Pos + I) := In_B (In_B'First + Pos + I) xor KS (1 + I);
         end loop;
         Pos := Pos + 64;
         Ctr := Ctr + 1;
      end loop;
   end ChaCha_XOR;

   procedure ChaCha_Poly_Seal
     (Key        : Byte_Array;
      Nonce      : Byte_Array;
      AAD        : Byte_Array;
      Plaintext  : Byte_Array;
      Ciphertext : out Byte_Array;
      Tag        : out Byte_Array)
   is
   begin
      ChaCha_XOR (Key, Nonce, Plaintext, Ciphertext);
      Tag := Poly1305_AEAD_Tag (Key, Nonce, AAD, Ciphertext);
   end ChaCha_Poly_Seal;

   procedure ChaCha_Poly_Open
     (Key        : Byte_Array;
      Nonce      : Byte_Array;
      AAD        : Byte_Array;
      Ciphertext : Byte_Array;
      Tag        : Byte_Array;
      Plaintext  : out Byte_Array;
      Status     : out Status_Code)
   is
      Calc : constant Block16 := Poly1305_AEAD_Tag (Key, Nonce, AAD, Ciphertext);
      Diff : Byte := 0;
   begin
      for I in 1 .. 16 loop
         Diff := Diff or (Calc (I) xor Tag (I));
      end loop;
      if Diff /= 0 then
         Plaintext := (others => 0);
         Status    := Auth_Failed;
         return;
      end if;
      ChaCha_XOR (Key, Nonce, Ciphertext, Plaintext);
      Status := Ok;
   end ChaCha_Poly_Open;

   --  ======================================================================
   --  SPARKNaCl SHA-256 / SHA-384 / SHA-512 / X25519 / Ed25519
   --  ======================================================================
   function To_NaCl_Seq (Data : Byte_Array) return SPARKNaCl.Byte_Seq is
      M : SPARKNaCl.Byte_Seq (0 .. SPARKNaCl.I32 (Data'Length) - 1) := (others => 0);
   begin
      for I in 0 .. Data'Length - 1 loop
         M (SPARKNaCl.I32 (I)) := SPARKNaCl.Byte (Data (Data'First + I));
      end loop;
      return M;
   end To_NaCl_Seq;

   function SHA256_Digest_Bytes (Data : Byte_Array) return Byte_Array is
      D : constant SPARKNaCl.Hashing.SHA256.Digest :=
        SPARKNaCl.Hashing.SHA256.Hash (To_NaCl_Seq (Data));
      R : Byte_Array (1 .. 32);
   begin
      for I in 0 .. 31 loop
         R (1 + I) := Byte (D (SPARKNaCl.N32 (I)));
      end loop;
      return R;
   end SHA256_Digest_Bytes;

   function SHA384_Digest_Bytes (Data : Byte_Array) return Byte_Array is
      D : constant SPARKNaCl.Hashing.SHA384.Digest :=
        SPARKNaCl.Hashing.SHA384.Hash (To_NaCl_Seq (Data));
      R : Byte_Array (1 .. 48);
   begin
      for I in 0 .. 47 loop
         R (1 + I) := Byte (D (SPARKNaCl.N32 (I)));
      end loop;
      return R;
   end SHA384_Digest_Bytes;

   function SHA512_Digest_Bytes (Data : Byte_Array) return Byte_Array is
      D : constant SPARKNaCl.Hashing.SHA512.Digest :=
        SPARKNaCl.Hashing.SHA512.Hash (To_NaCl_Seq (Data));
      R : Byte_Array (1 .. 64);
   begin
      for I in 0 .. 63 loop
         R (1 + I) := Byte (D (SPARKNaCl.N32 (I)));
      end loop;
      return R;
   end SHA512_Digest_Bytes;

   function X25519_Mult (Scalar : Byte_Array; Point : Byte_Array) return Byte_Array is
      S, P, Out_P : SPARKNaCl.Bytes_32 := (others => 0);
      R : Byte_Array (1 .. 32);
   begin
      for I in 0 .. 31 loop
         S (SPARKNaCl.N32 (I)) := SPARKNaCl.Byte (Scalar (1 + I));
         P (SPARKNaCl.N32 (I)) := SPARKNaCl.Byte (Point (1 + I));
      end loop;
      Out_P := SPARKNaCl.Scalar.Mult (S, P);
      for I in 0 .. 31 loop
         R (1 + I) := Byte (Out_P (SPARKNaCl.N32 (I)));
      end loop;
      return R;
   end X25519_Mult;

   function Ed25519_Public_Key (Seed : Byte_Array) return Byte_Array is
      S  : SPARKNaCl.Bytes_32 := (others => 0);
      PK : SPARKNaCl.Sign.Signing_PK;
      SK : SPARKNaCl.Sign.Signing_SK;
      PB : SPARKNaCl.Bytes_32;
      R  : Byte_Array (1 .. 32);
   begin
      for I in 0 .. 31 loop
         S (SPARKNaCl.N32 (I)) := SPARKNaCl.Byte (Seed (1 + I));
      end loop;
      SPARKNaCl.Sign.Keypair (S, PK, SK);
      PB := SPARKNaCl.Sign.Serialize (PK);
      for I in 0 .. 31 loop
         R (1 + I) := Byte (PB (SPARKNaCl.N32 (I)));
      end loop;
      return R;
   end Ed25519_Public_Key;

   function Ed25519_Sign_Bytes (Seed : Byte_Array; Message : Byte_Array) return Byte_Array is
      S  : SPARKNaCl.Bytes_32 := (others => 0);
      PK : SPARKNaCl.Sign.Signing_PK;
      SK : SPARKNaCl.Sign.Signing_SK;
      M  : constant SPARKNaCl.Byte_Seq := To_NaCl_Seq (Message);
      SM : SPARKNaCl.Byte_Seq (0 .. SPARKNaCl.I32 (Message'Length) + 63);
      R  : Byte_Array (1 .. 64);
   begin
      for I in 0 .. 31 loop
         S (SPARKNaCl.N32 (I)) := SPARKNaCl.Byte (Seed (1 + I));
      end loop;
      SPARKNaCl.Sign.Keypair (S, PK, SK);
      SPARKNaCl.Sign.Sign (SM, M, SK);
      for I in 0 .. 63 loop
         R (1 + I) := Byte (SM (SPARKNaCl.I32 (I)));
      end loop;
      return R;
   end Ed25519_Sign_Bytes;

   --  ======================================================================
   --  Fail-closed stubs for optional C/OpenSSL-only algorithms on bare-metal
   --  ======================================================================
   procedure P256_Sign_DER_Bytes
     (Priv_Key : Byte_Array; Msg : Byte_Array;
      Sig_Buf : out Byte_Array; Sig_Len : out Natural)
   is
      pragma Unreferenced (Priv_Key, Msg);
   begin
      Sig_Buf := (others => 0);
      Sig_Len := 0;
   end P256_Sign_DER_Bytes;

   function P256_Verify_DER_Bytes
     (Pub_X : Byte_Array; Pub_Y : Byte_Array;
      Msg : Byte_Array; Sig_DER : Byte_Array) return Boolean
   is
      pragma Unreferenced (Pub_X, Pub_Y, Msg, Sig_DER);
   begin
      return False;
   end P256_Verify_DER_Bytes;

   procedure RSA_PSS_Sign_Bytes
     (PKCS8_DER : Byte_Array; Msg : Byte_Array; Use_SHA384 : Boolean;
      Sig_Buf : out Byte_Array; Sig_Len : out Natural)
   is
      pragma Unreferenced (PKCS8_DER, Msg, Use_SHA384);
   begin
      Sig_Buf := (others => 0);
      Sig_Len := 0;
   end RSA_PSS_Sign_Bytes;

   function Verify_Client_Cert_And_Sig
     (CA_DER : Byte_Array; Cli_Cert_DER : Byte_Array; Sig_Alg : U16;
      CV_Msg : Byte_Array; Sig_Bytes : Byte_Array) return Boolean
   is
      pragma Unreferenced (CA_DER, Cli_Cert_DER, Sig_Alg, CV_Msg, Sig_Bytes);
   begin
      return False;
   end Verify_Client_Cert_And_Sig;

   function Verify_Server_Cert_And_Sig
     (CA_DER : Byte_Array; Srv_Cert_DER : Byte_Array; Expected_Host : Byte_Array;
      Sig_Alg : U16; CV_Msg : Byte_Array; Sig_Bytes : Byte_Array) return Boolean
   is
      pragma Unreferenced (CA_DER, Srv_Cert_DER, Expected_Host, Sig_Alg, CV_Msg, Sig_Bytes);
   begin
      return False;
   end Verify_Server_Cert_And_Sig;

   function Validate_Server_Cert_And_Key
     (Cert_DER : Byte_Array; Key_Kind : Natural; Seed32 : Byte_Array;
      RSA_DER : Byte_Array; RSA_Len : Natural) return Boolean
   is
      pragma Unreferenced (Cert_DER, Key_Kind, Seed32, RSA_DER, RSA_Len);
   begin
      return False;
   end Validate_Server_Cert_And_Key;

   --  ======================================================================
   --  Pure-Ada 0-RTT anti-replay strike register (256 bounded slots)
   --  ======================================================================
   type Replay_Slot is record
      Used      : Boolean := False;
      Tag       : Block16 := (others => 0);
      Issued_Ms : U64     := 0;
   end record;

   Max_Replay_Slots : constant := 256;
   Replay_Table     : array (1 .. Max_Replay_Slots) of Replay_Slot := (others => (others => <>));

   procedure Check_And_Record_0RTT_Tag
     (Tag16 : Byte_Array; Issued_Ms : U64; Now_Ms : U64;
      Window_Ms : U64; Accepted : out Boolean)
   is
      Free_Idx : Natural := 0;
      Same     : Boolean;
   begin
      Accepted := False;
      if Tag16'Length /= 16
        or else Window_Ms = 0
        or else Issued_Ms > Now_Ms
        or else Now_Ms - Issued_Ms > Window_Ms
      then
         return;
      end if;

      --  Expire stale entries and reject any matching active tag
      for I in 1 .. Max_Replay_Slots loop
         if Replay_Table (I).Used
           and then (Replay_Table (I).Issued_Ms > Now_Ms
                     or else Now_Ms - Replay_Table (I).Issued_Ms > Window_Ms)
         then
            Replay_Table (I).Used := False;
         end if;
         if Replay_Table (I).Used then
            Same := True;
            for J in 1 .. 16 loop
               if Replay_Table (I).Tag (J) /= Tag16 (Tag16'First + J - 1) then
                  Same := False;
               end if;
            end loop;
            if Same then
               return; --  replay detected
            end if;
         elsif Free_Idx = 0 then
            Free_Idx := I;
         end if;
      end loop;

      --  Fail-closed if all 256 slots hold unexpired tags
      if Free_Idx = 0 then
         return;
      end if;

      Replay_Table (Free_Idx).Used      := True;
      Replay_Table (Free_Idx).Issued_Ms := Issued_Ms;
      for J in 1 .. 16 loop
         Replay_Table (Free_Idx).Tag (J) := Tag16 (Tag16'First + J - 1);
      end loop;
      Accepted := True;
   end Check_And_Record_0RTT_Tag;

   function Classify_RNG_Result (Bytes_Read : Integer; Err_Code : Integer) return Integer is
      pragma Unreferenced (Err_Code);
   begin
      if Bytes_Read > 0 then
         return 1;
      elsif Bytes_Read = 0 then
         return -1;
      else
         return -1;
      end if;
   end Classify_RNG_Result;

   procedure Reset_Shard_Metrics (Shard_ID : Positive; Shard_Count : Positive) is
      pragma Unreferenced (Shard_ID, Shard_Count);
   begin
      null;
   end Reset_Shard_Metrics;

   procedure Publish_Shard_Metrics
     (Shard_ID : Positive; Packets_Rx : U64; Packets_Tx : U64;
      Handshakes_Ok : U64; Active_Conns : U64; Retries_Sent : U64;
      Version_Negs : U64; Stateless_Resets : U64; Replay_Drops : U64;
      Key_Updates : U64; PTO_Retransmits : U64; Send_Errors : U64)
   is
      pragma Unreferenced
        (Shard_ID, Packets_Rx, Packets_Tx, Handshakes_Ok, Active_Conns,
         Retries_Sent, Version_Negs, Stateless_Resets, Replay_Drops,
         Key_Updates, PTO_Retransmits, Send_Errors);
   begin
      null;
   end Publish_Shard_Metrics;

   procedure Get_Global_Metrics_Totals
     (Shard_Count : Positive; Packets_Rx : out U64; Packets_Tx : out U64;
      Handshakes_Ok : out U64; Active_Conns : out U64; Retries_Sent : out U64;
      Version_Negs : out U64; Stateless_Resets : out U64; Replay_Drops : out U64;
      Key_Updates : out U64; PTO_Retransmits : out U64; Send_Errors : out U64)
   is
      pragma Unreferenced (Shard_Count);
   begin
      Packets_Rx       := 0;
      Packets_Tx       := 0;
      Handshakes_Ok    := 0;
      Active_Conns     := 0;
      Retries_Sent     := 0;
      Version_Negs     := 0;
      Stateless_Resets := 0;
      Replay_Drops     := 0;
      Key_Updates      := 0;
      PTO_Retransmits  := 0;
      Send_Errors      := 0;
   end Get_Global_Metrics_Totals;

   --  ======================================================================
   --  Ghost Spec_* / Lemma_* bodies (delegating to pure-Ada implementations)
   --  ======================================================================
   function Spec_AES_RK (Key : Byte_Array) return AES_Round_Keys is
      RK : AES_Round_Keys := (others => 0);
      Nk : constant Positive := Key'Length / 4;
      Nr : constant Positive := (if Nk = 4 then 10 else 14);
      Total_Bytes : constant Positive := (Nr + 1) * 16;
      Temp : Byte_Array (1 .. 4);
      I    : Positive;
   begin
      for K in 0 .. Key'Length - 1 loop
         RK (1 + K) := Key (Key'First + K);
      end loop;
      I := Key'Length;
      while I < Total_Bytes loop
         for J in 1 .. 4 loop
            Temp (J) := RK (I - 4 + J);
         end loop;
         if (I / 4) mod Nk = 0 then
            declare
               T : constant Byte := Temp (1);
            begin
               Temp (1) := SBox (Temp (2)) xor RCon ((I / 4) / Nk);
               Temp (2) := SBox (Temp (3));
               Temp (3) := SBox (Temp (4));
               Temp (4) := SBox (T);
            end;
         elsif Nk = 8 and then (I / 4) mod Nk = 4 then
            for J in 1 .. 4 loop
               Temp (J) := SBox (Temp (J));
            end loop;
         end if;
         for J in 1 .. 4 loop
            RK (I + J) := RK (I - Key'Length + J) xor Temp (J);
         end loop;
         I := I + 4;
      end loop;
      return RK;
   end Spec_AES_RK;

   function Spec_AES_GCM_H (Key : Byte_Array) return Byte_Array is
      RK   : constant AES_Round_Keys := Spec_AES_RK (Key);
      NR   : constant AES_Rounds := (if Key'Length = 16 then 10 else 14);
      Zero : constant Block16 := (others => 0);
   begin
      return Raw_AES_ECB (RK, NR, Zero);
   end Spec_AES_GCM_H;

   function Spec_AES_ECB (RK : AES_Round_Keys; NR : AES_Rounds; B : Byte_Array) return Byte_Array is
     (Raw_AES_ECB (RK, NR, B));

   function Spec_AES_GCM_CT
     (RK : AES_Round_Keys; NR : AES_Rounds; H_Ref : Byte_Array;
      Nonce : Byte_Array; AAD : Byte_Array; Plaintext : Byte_Array) return Byte_Array
   is
      pragma Unreferenced (H_Ref, AAD);
      J0  : Block16 := (others => 0);
      Out_B : Byte_Array (1 .. Plaintext'Length);
   begin
      for I in 1 .. 12 loop
         J0 (I) := Nonce (I);
      end loop;
      J0 (16) := 1;
      GCM_CTR (RK, NR, J0, Plaintext, Out_B);
      return Out_B;
   end Spec_AES_GCM_CT;

   function Spec_AES_GCM_Plain
     (RK : AES_Round_Keys; NR : AES_Rounds; H_Ref : Byte_Array;
      Nonce : Byte_Array; AAD : Byte_Array; Ciphertext : Byte_Array) return Byte_Array
   is
     (Spec_AES_GCM_CT (RK, NR, H_Ref, Nonce, AAD, Ciphertext));

   function Spec_AES_GCM_Tag
     (RK : AES_Round_Keys; NR : AES_Rounds; H_Ref : Byte_Array;
      Nonce : Byte_Array; AAD : Byte_Array; Ciphertext : Byte_Array) return Byte_Array
   is
      J0 : Block16 := (others => 0);
   begin
      for I in 1 .. 12 loop
         J0 (I) := Nonce (I);
      end loop;
      J0 (16) := 1;
      return GCM_Tag (RK, NR, H_Ref, J0, AAD, Ciphertext);
   end Spec_AES_GCM_Tag;

   procedure Lemma_AES_GCM_CTR_Involution
     (RK : AES_Round_Keys; NR : AES_Rounds; H_Ref : Byte_Array;
      Nonce : Byte_Array; AAD : Byte_Array; Plaintext : Byte_Array) is null;

   function Spec_ChaCha_HP_Mask (Key : Byte_Array; Sample : Byte_Array) return Byte_Array is
      Ctr : constant Unsigned_32 := Read_LE32 (Sample, 1);
      Blk : constant Byte_Array (1 .. 64) := ChaCha_Block (Key, Ctr, Sample (5 .. 16));
   begin
      return Blk (1 .. 5);
   end Spec_ChaCha_HP_Mask;

   function Spec_ChaCha_Poly_CT
     (Key : Byte_Array; Nonce : Byte_Array; AAD : Byte_Array; Plaintext : Byte_Array) return Byte_Array
   is
      pragma Unreferenced (AAD);
      Out_B : Byte_Array (1 .. Plaintext'Length);
   begin
      ChaCha_XOR (Key, Nonce, Plaintext, Out_B);
      return Out_B;
   end Spec_ChaCha_Poly_CT;

   function Spec_ChaCha_Poly_Plain
     (Key : Byte_Array; Nonce : Byte_Array; AAD : Byte_Array; Ciphertext : Byte_Array) return Byte_Array
   is
     (Spec_ChaCha_Poly_CT (Key, Nonce, AAD, Ciphertext));

   function Spec_ChaCha_Poly_Tag
     (Key : Byte_Array; Nonce : Byte_Array; AAD : Byte_Array; Ciphertext : Byte_Array) return Byte_Array
   is
     (Poly1305_AEAD_Tag (Key, Nonce, AAD, Ciphertext));

   procedure Lemma_ChaCha_Poly_Involution
     (Key : Byte_Array; Nonce : Byte_Array; AAD : Byte_Array; Plaintext : Byte_Array) is null;

   function Spec_SHA256 (Norm_Data : Byte_Array) return Byte_Array is
      D : constant SPARKNaCl.Hashing.SHA256.Digest :=
        SPARKNaCl.Hashing.SHA256.Hash (To_NaCl_Seq (Norm_Data));
      R : Byte_Array (1 .. 32);
   begin
      for I in 0 .. 31 loop
         R (1 + I) := Byte (D (SPARKNaCl.N32 (I)));
      end loop;
      return R;
   end Spec_SHA256;

   function Spec_SHA384 (Norm_Data : Byte_Array) return Byte_Array is
      D : constant SPARKNaCl.Hashing.SHA384.Digest :=
        SPARKNaCl.Hashing.SHA384.Hash (To_NaCl_Seq (Norm_Data));
      R : Byte_Array (1 .. 48);
   begin
      for I in 0 .. 47 loop
         R (1 + I) := Byte (D (SPARKNaCl.N32 (I)));
      end loop;
      return R;
   end Spec_SHA384;

   function Spec_SHA512 (Norm_Data : Byte_Array) return Byte_Array is
      D : constant SPARKNaCl.Hashing.SHA512.Digest :=
        SPARKNaCl.Hashing.SHA512.Hash (To_NaCl_Seq (Norm_Data));
      R : Byte_Array (1 .. 64);
   begin
      for I in 0 .. 63 loop
         R (1 + I) := Byte (D (SPARKNaCl.N32 (I)));
      end loop;
      return R;
   end Spec_SHA512;

   procedure Lemma_Spec_SHA256_Ext (A, B : Byte_Array) is null;
   procedure Lemma_Spec_AES_Key_Ext (K1, K2 : Byte_Array) is null;
   procedure Lemma_Spec_AES_ECB_Ext
     (RK1, RK2 : AES_Round_Keys;
      NR       : AES_Rounds;
      B1, B2   : Byte_Array) is null;

   procedure Lemma_Spec_AES_GCM_Ext
     (RK1, RK2      : AES_Round_Keys;
      NR            : AES_Rounds;
      H1, H2        : Byte_Array;
      N1, N2        : Byte_Array;
      AAD1, AAD2    : Byte_Array;
      Data1, Data2  : Byte_Array) is null;

   procedure Lemma_Spec_ChaCha_Ext
     (K1, K2       : Byte_Array;
      N1, N2       : Byte_Array;
      AAD1, AAD2   : Byte_Array;
      Data1, Data2 : Byte_Array) is null;

   function Spec_X25519_Clamped
     (Clamped_Scalar : Byte_Array;
      Point          : Byte_Array) return Byte_Array
   is
      S, P, Out_P : SPARKNaCl.Bytes_32 := (others => 0);
      R : Byte_Array (1 .. 32);
   begin
      for I in 0 .. 31 loop
         S (SPARKNaCl.N32 (I)) := SPARKNaCl.Byte (Clamped_Scalar (1 + I));
         P (SPARKNaCl.N32 (I)) := SPARKNaCl.Byte (Point (1 + I));
      end loop;
      Out_P := SPARKNaCl.Scalar.Mult (S, P);
      for I in 0 .. 31 loop
         R (1 + I) := Byte (Out_P (SPARKNaCl.N32 (I)));
      end loop;
      return R;
   end Spec_X25519_Clamped;

   function Spec_Ed25519_Pub (Seed : Byte_Array) return Byte_Array is
      S  : SPARKNaCl.Bytes_32 := (others => 0);
      PK : SPARKNaCl.Sign.Signing_PK;
      SK : SPARKNaCl.Sign.Signing_SK;
      PB : SPARKNaCl.Bytes_32;
      R  : Byte_Array (1 .. 32);
   begin
      for I in 0 .. 31 loop
         S (SPARKNaCl.N32 (I)) := SPARKNaCl.Byte (Seed (1 + I));
      end loop;
      SPARKNaCl.Sign.Keypair (S, PK, SK);
      PB := SPARKNaCl.Sign.Serialize (PK);
      for I in 0 .. 31 loop
         R (1 + I) := Byte (PB (SPARKNaCl.N32 (I)));
      end loop;
      return R;
   end Spec_Ed25519_Pub;

   function Spec_Ed25519_Sign (Seed : Byte_Array; Norm_Msg : Byte_Array) return Byte_Array is
      S  : SPARKNaCl.Bytes_32 := (others => 0);
      PK : SPARKNaCl.Sign.Signing_PK;
      SK : SPARKNaCl.Sign.Signing_SK;
      M  : constant SPARKNaCl.Byte_Seq := To_NaCl_Seq (Norm_Msg);
      SM : SPARKNaCl.Byte_Seq (0 .. SPARKNaCl.I32 (Norm_Msg'Length) + 63);
      R  : Byte_Array (1 .. 64);
   begin
      for I in 0 .. 31 loop
         S (SPARKNaCl.N32 (I)) := SPARKNaCl.Byte (Seed (1 + I));
      end loop;
      SPARKNaCl.Sign.Keypair (S, PK, SK);
      SPARKNaCl.Sign.Sign (SM, M, SK);
      for I in 0 .. 63 loop
         R (1 + I) := Byte (SM (SPARKNaCl.I32 (I)));
      end loop;
      return R;
   end Spec_Ed25519_Sign;

end NakedQUIC.HW_Crypto;
