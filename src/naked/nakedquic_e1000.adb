with System;
with System.Storage_Elements;        use System.Storage_Elements;
with NakedCore;
with NakedCore.Drivers.Serial;
with NakedCore.Arch.X86_64.IO;       use NakedCore.Arch.X86_64.IO;
with NakedCore.Arch.X86_64.Platform;

with NakedCore.Drivers.PCI;
with NakedCore.CPU;

package body NakedQUIC_E1000 is
   package PCI renames NakedCore.Drivers.PCI;
   use type NakedCore.Status_Code;
   use type IPv4_Address;

   TX_Lock_Byte : aliased NakedCore.Byte := 0;
   type MAC_Cache_Entry is record
      Valid : Boolean      := False;
      IP    : IPv4_Address := (0, 0, 0, 0);
      MAC   : MAC_Address  := Zero_MAC;
   end record;
   MAC_Cache    : array (0 .. 15) of MAC_Cache_Entry;
   Cached_Cfg   : Static_IPv4_Config;
   Cached_UDP   : NakedCore.Networking.UDP.UDP_Table;
   Cached_Ready : Boolean := False;

   package Ser renames NakedCore.Drivers.Serial;

   --  Intel 8254x / I219-LM (e1000e) MMIO Register Offsets
   REG_CTRL        : constant Unsigned_64 := 16#0000#;
   REG_STATUS      : constant Unsigned_64 := 16#0008#;
   REG_EERD        : constant Unsigned_64 := 16#0014#;
   REG_CTRL_EXT    : constant Unsigned_64 := 16#0018#;
   REG_MDIC        : constant Unsigned_64 := 16#0020#;
   REG_FEXTNVM6    : constant Unsigned_64 := 16#0010#;
   REG_FEXTNVM7    : constant Unsigned_64 := 16#00E4#;
   REG_FWSM        : constant Unsigned_64 := 16#5B54#;
   REG_FEXTNVM9    : constant Unsigned_64 := 16#5B60#;
   REG_FEXTNVM11   : constant Unsigned_64 := 16#5BBC#;
   FWSM_ULP_CFG_DONE : constant Unsigned_32 := 16#0000_0400#;
   FEXTNVM6_REQ_PLL  : constant Unsigned_32 := 16#0000_0100#;
   FEXTNVM7_DIS_SMB  : constant Unsigned_32 := 16#0000_0020#;
   REG_ICR         : constant Unsigned_64 := 16#00C0#;
   REG_ITR         : constant Unsigned_64 := 16#00C4#;
   REG_IMC         : constant Unsigned_64 := 16#00D8#;
   REG_RCTL        : constant Unsigned_64 := 16#0100#;
   REG_TCTL        : constant Unsigned_64 := 16#0400#;
   REG_TIPG        : constant Unsigned_64 := 16#0410#;
   REG_MPC         : constant Unsigned_64 := 16#4010#;
   REG_GPRC        : constant Unsigned_64 := 16#4074#;
   REG_TPR         : constant Unsigned_64 := 16#40D0#;
   REG_TPT         : constant Unsigned_64 := 16#40D4#;
   REG_PHPM        : constant Unsigned_64 := 16#0E14#;
   REG_EXTCNF_CTRL : constant Unsigned_64 := 16#0F00#;
   REG_RDBAL  : constant Unsigned_64 := 16#2800#;
   REG_RDBAH  : constant Unsigned_64 := 16#2804#;
   REG_RDLEN  : constant Unsigned_64 := 16#2808#;
   REG_RDH    : constant Unsigned_64 := 16#2810#;
   REG_RDT    : constant Unsigned_64 := 16#2818#;
   REG_RXDCTL : constant Unsigned_64 := 16#2828#;
   REG_TDBAL  : constant Unsigned_64 := 16#3800#;
   REG_TDBAH  : constant Unsigned_64 := 16#3804#;
   REG_TDLEN  : constant Unsigned_64 := 16#3808#;
   REG_TDH    : constant Unsigned_64 := 16#3810#;
   REG_TDT    : constant Unsigned_64 := 16#3818#;
   REG_TXDCTL : constant Unsigned_64 := 16#3828#;
   REG_TARC0  : constant Unsigned_64 := 16#3840#;
   REG_RFCTL  : constant Unsigned_64 := 16#5008#;
   REG_MTA    : constant Unsigned_64 := 16#5200#;
   REG_RAL0   : constant Unsigned_64 := 16#5400#;
   REG_RAH0   : constant Unsigned_64 := 16#5404#;

   --  Control & Descriptor Bitmasks
   CTRL_SLU          : constant Unsigned_32 := 16#0000_0040#;
   CTRL_ASDE         : constant Unsigned_32 := 16#0000_0020#;
   CTRL_RST          : constant Unsigned_32 := 16#0400_0000#;
   CTRL_RFCE         : constant Unsigned_32 := 16#0800_0000#;
   CTRL_TFCE         : constant Unsigned_32 := 16#1000_0000#;
   CTRL_EXT_DRV_LOAD : constant Unsigned_32 := 16#1000_0000#;
   RXDCTL_ENABLE  : constant Unsigned_32 := 16#0200_0000#;
   TXDCTL_ENABLE  : constant Unsigned_32 := 16#0200_0000#;
   TARC0_EN       : constant Unsigned_32 := 16#0000_0400#;

   RCTL_EN        : constant Unsigned_32 := 16#0000_0002#;
   RCTL_SBP       : constant Unsigned_32 := 16#0000_0004#;
   RCTL_UPE       : constant Unsigned_32 := 16#0000_0008#;
   RCTL_MPE       : constant Unsigned_32 := 16#0000_0010#;
   RCTL_BAM       : constant Unsigned_32 := 16#0000_8000#;
   RCTL_SECRC     : constant Unsigned_32 := 16#0400_0000#;

   TCTL_EN        : constant Unsigned_32 := 16#0000_0002#;
   TCTL_PSP       : constant Unsigned_32 := 16#0000_0008#;
   TCTL_CT_15     : constant Unsigned_32 := 16#0000_00F0#;
   TCTL_COLD_FULL : constant Unsigned_32 := 16#0004_0000#;

   TX_CMD_EOP     : constant Unsigned_8  := 16#01#;
   TX_CMD_IFCS    : constant Unsigned_8  := 16#02#;
   TX_CMD_RS      : constant Unsigned_8  := 16#08#;
   DESC_STAT_DD   : constant Unsigned_8  := 16#01#;

   Num_Desc : constant := 256;
   Max_Eth_Frame_Size : constant Positive := Max_Frame_Bytes;
   subtype Desc_Index is Natural range 0 .. Num_Desc - 1;
   type Packet_Buf is array (1 .. 2048) of Byte;
   TX_Full_Drops : Unsigned_64 := 0;
   PCI_VID_Saved : Unsigned_16 := 0;
   PCI_DID_Saved : Unsigned_16 := 0;

   type E1000_RX_Desc is record
      Buffer_Addr : Unsigned_64 := 0;
      Length      : Unsigned_16 := 0;
      Checksum    : Unsigned_16 := 0;
      Status      : Unsigned_8  := 0;
      Errors      : Unsigned_8  := 0;
      Special     : Unsigned_16 := 0;
   end record
     with Size => 128;

   for E1000_RX_Desc use record
      Buffer_Addr at 0  range 0 .. 63;
      Length      at 8  range 0 .. 15;
      Checksum    at 10 range 0 .. 15;
      Status      at 12 range 0 .. 7;
      Errors      at 13 range 0 .. 7;
      Special     at 14 range 0 .. 15;
   end record;

   type E1000_TX_Desc is record
      Buffer_Addr : Unsigned_64 := 0;
      Length      : Unsigned_16 := 0;
      CSO         : Unsigned_8  := 0;
      CMD         : Unsigned_8  := 0;
      Status      : Unsigned_8  := 0;
      CSS         : Unsigned_8  := 0;
      Special     : Unsigned_16 := 0;
   end record
     with Size => 128;

   for E1000_TX_Desc use record
      Buffer_Addr at 0  range 0 .. 63;
      Length      at 8  range 0 .. 15;
      CSO         at 10 range 0 .. 7;
      CMD         at 11 range 0 .. 7;
      Status      at 12 range 0 .. 7;
      CSS         at 13 range 0 .. 7;
      Special     at 14 range 0 .. 15;
   end record;

   type RX_Ring_Array is array (Desc_Index) of aliased E1000_RX_Desc
     with Alignment => 128, Volatile_Components;
   type TX_Ring_Array is array (Desc_Index) of aliased E1000_TX_Desc
     with Alignment => 128, Volatile_Components;

   type DMA_Buf_Array is array (Desc_Index) of aliased Packet_Buf
     with Alignment => 64;

   Active_MMIO : Unsigned_64 := 0;
   Driver_Up   : Boolean     := False;
   RX_Ring     : aliased RX_Ring_Array;
   TX_Ring     : aliased TX_Ring_Array;
   RX_Bufs     : aliased DMA_Buf_Array;
   TX_Bufs     : aliased DMA_Buf_Array;
   RX_Cur      : Desc_Index  := 0;
   TX_Cur      : Desc_Index  := 0;
   RX_Count    : Unsigned_64 := 0;
   TX_Count    : Unsigned_64 := 0;
   Last_RDH    : Unsigned_32 := 16#FFFF_FFFF#;
   Last_TDH    : Unsigned_32 := 16#FFFF_FFFF#;
   Last_RX_Cnt : Unsigned_64 := 0;
   Last_TX_Cnt : Unsigned_64 := 0;
   Last_ST_LU  : Unsigned_32 := 16#FFFF_FFFF#;
   Dump_Count  : Natural     := 0;

   function Phys_Of (A : System.Address) return Unsigned_64 is
   begin
      return Unsigned_64 (To_Integer (A));
   end Phys_Of;

   function Read_Reg (Off : Unsigned_64) return Unsigned_32 is
   begin
      return MMIO_Read_32 (Active_MMIO + Off);
   end Read_Reg;

   procedure Write_Reg (Off : Unsigned_64; Val : Unsigned_32) is
   begin
      MMIO_Write_32 (Active_MMIO + Off, Val);
   end Write_Reg;

   MDIC_OP_WRITE      : constant Unsigned_32 := 16#0400_0000#;
   MDIC_OP_READ       : constant Unsigned_32 := 16#0800_0000#;
   MDIC_READY         : constant Unsigned_32 := 16#1000_0000#;
   MDIC_ERROR         : constant Unsigned_32 := 16#4000_0000#;
   EXTCNF_SWFLAG      : constant Unsigned_32 := 16#0000_0020#;
   PHPM_WAKE_CLEAR    : constant Unsigned_32 := 16#0000_006F#;

   procedure MDIC_Read
     (PHY_Addr : Unsigned_32;
      Reg_Addr : Unsigned_32;
      Data_Out : out Unsigned_16;
      Ok       : out Boolean)
   is
      Cmd : constant Unsigned_32 :=
        MDIC_OP_READ
        or Shift_Left (PHY_Addr and 16#1F#, 21)
        or Shift_Left (Reg_Addr and 16#1F#, 16);
      Val : Unsigned_32;
   begin
      Data_Out := 0;
      Ok       := False;
      Write_Reg (REG_MDIC, Cmd);
      for Poll in 1 .. 50_000 loop
         pragma Unreferenced (Poll);
         Val := Read_Reg (REG_MDIC);
         if (Val and MDIC_READY) /= 0 then
            if (Val and MDIC_ERROR) = 0 then
               Data_Out := Unsigned_16 (Val and 16#FFFF#);
               Ok       := True;
            end if;
            return;
         end if;
         CPU_Pause;
      end loop;
   end MDIC_Read;

   procedure MDIC_Write
     (PHY_Addr : Unsigned_32;
      Reg_Addr : Unsigned_32;
      Data_In  : Unsigned_16;
      Ok       : out Boolean)
   is
      Cmd : constant Unsigned_32 :=
        MDIC_OP_WRITE
        or Shift_Left (PHY_Addr and 16#1F#, 21)
        or Shift_Left (Reg_Addr and 16#1F#, 16)
        or Unsigned_32 (Data_In);
      Val : Unsigned_32;
   begin
      Ok := False;
      Write_Reg (REG_MDIC, Cmd);
      for Poll in 1 .. 50_000 loop
         pragma Unreferenced (Poll);
         Val := Read_Reg (REG_MDIC);
         if (Val and MDIC_READY) /= 0 then
            Ok := ((Val and MDIC_ERROR) = 0);
            return;
         end if;
         CPU_Pause;
      end loop;
   end MDIC_Write;

   procedure Power_Up_I219_PHY is
      PHPM_Old   : Unsigned_32;
      PHPM_New   : Unsigned_32;
      Sw_Owned   : Boolean := False;
      PHY_Addr   : Unsigned_32 := 1;
      PHY_Found  : Boolean := False;
      ID1        : Unsigned_16 := 0;
      BMCR_Old   : Unsigned_16 := 0;
      BMCR_New   : Unsigned_16 := 0;
      BMSR_Val   : Unsigned_16 := 0;
      Ok         : Boolean := False;
   begin
      --  0. Inspect PCH/ME Firmware & ULP state (FWSM / FEXTNVM6/7/9/11)
      declare
         FWSM_Val  : constant Unsigned_32 := Read_Reg (REG_FWSM);
         CEXT_Val  : constant Unsigned_32 := Read_Reg (REG_CTRL_EXT);
         ECNF_Val  : constant Unsigned_32 := Read_Reg (REG_EXTCNF_CTRL);
         FN6_Val   : constant Unsigned_32 := Read_Reg (REG_FEXTNVM6);
         FN7_Val   : constant Unsigned_32 := Read_Reg (REG_FEXTNVM7);
         FN9_Val   : constant Unsigned_32 := Read_Reg (REG_FEXTNVM9);
         FN11_Val  : constant Unsigned_32 := Read_Reg (REG_FEXTNVM11);
      begin
         Ser.Put_String ("[I219] FWSM=");
         Ser.Put_Hex_64 (NakedCore.Word_64 (FWSM_Val));
         Ser.Put_String (" CEXT=");
         Ser.Put_Hex_64 (NakedCore.Word_64 (CEXT_Val));
         Ser.Put_String (" ECNF=");
         Ser.Put_Hex_64 (NakedCore.Word_64 (ECNF_Val));
         Ser.New_Line;
         Ser.Put_String ("[I219] FN6=");
         Ser.Put_Hex_64 (NakedCore.Word_64 (FN6_Val));
         Ser.Put_String (" FN7=");
         Ser.Put_Hex_64 (NakedCore.Word_64 (FN7_Val));
         Ser.Put_String (" FN9=");
         Ser.Put_Hex_64 (NakedCore.Word_64 (FN9_Val));
         Ser.Put_String (" FN11=");
         Ser.Put_Hex_64 (NakedCore.Word_64 (FN11_Val));
         Ser.New_Line;

         if (FWSM_Val and FWSM_ULP_CFG_DONE) /= 0 then
            Ser.Put_Line ("[I219] ULP_CFG_DONE=1 -> clearing FEXTNVM6/7 ULP bits...");
            Write_Reg (REG_FEXTNVM6, FN6_Val or FEXTNVM6_REQ_PLL);
            Write_Reg (REG_FEXTNVM7, FN7_Val and not FEXTNVM7_DIS_SMB);
            Memory_Fence;
            for Poll in 1 .. 50_000 loop
               pragma Unreferenced (Poll);
               exit when (Read_Reg (REG_FWSM) and FWSM_ULP_CFG_DONE) = 0;
               CPU_Pause;
            end loop;
            Ser.Put_String ("[I219] FWSM after ULP wake=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (Read_Reg (REG_FWSM)));
            Ser.New_Line;
         elsif (FN6_Val and FEXTNVM6_REQ_PLL) = 0 then
            --  Per Linux e1000e (ich8lan.c), keep PLL clock requested on I219
            --  during link bring-up (FN6=0x80000E00 had bit 8 = 0).
            Write_Reg (REG_FEXTNVM6, FN6_Val or FEXTNVM6_REQ_PLL);
            Memory_Fence;
            Ser.Put_String ("[I219] Set FN6.REQ_PLL_CLK -> ");
            Ser.Put_Hex_64 (NakedCore.Word_64 (Read_Reg (REG_FEXTNVM6)));
            Ser.New_Line;
         end if;
      end;

      --  1. Clear Smart Power Down, LPLU, Non-D0a GbE Disable & Go Link Disconnect
      PHPM_Old := Read_Reg (REG_PHPM);
      PHPM_New := PHPM_Old and not PHPM_WAKE_CLEAR;
      if PHPM_New /= PHPM_Old then
         Write_Reg (REG_PHPM, PHPM_New);
         Memory_Fence;
         PHPM_New := Read_Reg (REG_PHPM);
      end if;

      Ser.Put_String ("[I219] PHPM=");
      Ser.Put_Hex_64 (NakedCore.Word_64 (PHPM_Old));
      Ser.Put_String (" -> ");
      Ser.Put_Hex_64 (NakedCore.Word_64 (PHPM_New));
      Ser.New_Line;

      --  2. Acquire EXTCNF_CTRL.SWFLAG (bounded) before touching MDIC
      for Try in 1 .. 5_000 loop
         pragma Unreferenced (Try);
         if (Read_Reg (REG_EXTCNF_CTRL) and EXTCNF_SWFLAG) = 0 then
            Write_Reg (REG_EXTCNF_CTRL, Read_Reg (REG_EXTCNF_CTRL) or EXTCNF_SWFLAG);
            if (Read_Reg (REG_EXTCNF_CTRL) and EXTCNF_SWFLAG) /= 0 then
               Sw_Owned := True;
               exit;
            end if;
         end if;
         CPU_Pause;
      end loop;

      --  3. Probe PHY address (I219-LM is typically addr 2, sometimes 1)
      for Cand in Unsigned_32 range 1 .. 2 loop
         MDIC_Read (Cand, 2, ID1, Ok);
         if Ok and then ID1 /= 0 and then ID1 /= 16#FFFF# then
            PHY_Addr  := Cand;
            PHY_Found := True;
            exit;
         end if;
      end loop;

      if PHY_Found then
         declare
            ANAR_Val  : Unsigned_16 := 0;
            LPA_Val   : Unsigned_16 := 0;
            GCTL_Val  : Unsigned_16 := 0;
            GSTAT_Val : Unsigned_16 := 0;
         begin
            --  Advertise symmetric + asymmetric Pause (flow control, matching
            --  Linux e1000e on I219-LM) alongside 10/100/1000 capabilities.
            MDIC_Read (PHY_Addr, 4, ANAR_Val, Ok);
            if Ok and then (ANAR_Val and 16#0C00#) /= 16#0C00# then
               MDIC_Write (PHY_Addr, 4, ANAR_Val or 16#0C00#, Ok);
            end if;

            --  Clear POWER_DOWN/ISOLATE if set, and restart AN cleanly once
            --  with Pause advertised.
            MDIC_Read (PHY_Addr, 0, BMCR_Old, Ok);
            if Ok then
               BMCR_New := (BMCR_Old and not Unsigned_16'(16#0C00#)) or 16#1200#;
               MDIC_Write (PHY_Addr, 0, BMCR_New, Ok);
            else
               BMCR_New := BMCR_Old;
            end if;

            --  Double-read BMSR (bit 2 is latch-low)
            MDIC_Read (PHY_Addr, 1, BMSR_Val, Ok);
            MDIC_Read (PHY_Addr, 1, BMSR_Val, Ok);
            MDIC_Read (PHY_Addr, 4, ANAR_Val, Ok);
            MDIC_Read (PHY_Addr, 5, LPA_Val, Ok);
            MDIC_Read (PHY_Addr, 9, GCTL_Val, Ok);
            MDIC_Read (PHY_Addr, 10, GSTAT_Val, Ok);

            Ser.Put_String ("[I219] PHY addr=");
            Ser.Put_U64 (NakedCore.Word_64 (PHY_Addr));
            Ser.Put_String (" ID1=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (ID1));
            Ser.Put_String (" BMCR=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (BMCR_Old));
            Ser.Put_String ("->");
            Ser.Put_Hex_64 (NakedCore.Word_64 (BMCR_New));
            Ser.Put_String (" BMSR=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (BMSR_Val));
            Ser.New_Line;
            Ser.Put_String ("[I219] ANAR=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (ANAR_Val));
            Ser.Put_String (" LPA=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (LPA_Val));
            Ser.Put_String (" 1G_C=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (GCTL_Val));
            Ser.Put_String (" 1G_S=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (GSTAT_Val));
            Ser.New_Line;
         end;
      else
         Ser.Put_Line ("[I219] PHY MDIC probe: no valid PHY ID on addr 1..2");
      end if;

      if Sw_Owned then
         Write_Reg (REG_EXTCNF_CTRL, Read_Reg (REG_EXTCNF_CTRL) and not EXTCNF_SWFLAG);
      end if;
   end Power_Up_I219_PHY;

   procedure Read_EEPROM_Word
     (Word_Addr : Unsigned_8;
      Word_Out  : out Unsigned_16;
      Ok        : out Boolean)
   is
      V : Unsigned_32;
   begin
      Word_Out := 0;
      Ok       := False;
      Write_Reg (REG_EERD, Shift_Left (Unsigned_32 (Word_Addr), 8) or 16#01#);
      for Poll in 1 .. 10_000 loop
         pragma Unreferenced (Poll);
         V := Read_Reg (REG_EERD);
         if (V and 16#10#) /= 0 then
            Word_Out := Unsigned_16 (Shift_Right (V, 16) and 16#FFFF#);
            Ok       := True;
            return;
         end if;
         CPU_Pause;
      end loop;
   end Read_EEPROM_Word;

   procedure Init_Intel_E1000
     (MMIO_Base : Unsigned_64;
      MAC_Out   : out MAC_Address;
      Success   : out Boolean;
      Is_I219   : Boolean := False)
   is
      Map_OK      : Boolean;
      Discard     : Unsigned_32;
      Pre_RAL_Val : Unsigned_32;
      Pre_RAH_Val : Unsigned_32;
      RAL_Val     : Unsigned_32;
      RAH_Val     : Unsigned_32;
      W0, W1, W2  : Unsigned_16;
      Ok0, Ok1, Ok2 : Boolean;
      RX_Phys     : Unsigned_64;
      TX_Phys     : Unsigned_64;
   begin
      MAC_Out   := (others => 0);
      Success   := False;
      Driver_Up := False;

      if MMIO_Base = 0 then
         return;
      end if;

      --  Map the 128 KiB PCIe BAR0 region as Uncached MMIO via NakedCore
      NakedCore.Arch.X86_64.Platform.Ensure_Physical_Mapped
        (Phys_Base  => MMIO_Base,
         Size_Bytes => 16#0002_0000#,
         Is_MMIO    => True,
         Success    => Map_OK);
      if not Map_OK then
         return;
      end if;

      Active_MMIO := MMIO_Base;

      if Is_I219 then
         Ser.Put_Line ("[I219] 1: MMIO mapped, reading CTRL/STATUS...");
         declare
            C0 : constant Unsigned_32 := Read_Reg (REG_CTRL);
            S0 : constant Unsigned_32 := Read_Reg (REG_STATUS);
         begin
            Ser.Put_String ("[I219] 2: CTRL=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (C0));
            Ser.Put_String (" STATUS=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (S0));
            Ser.New_Line;
            if C0 = 16#FFFF_FFFF# then
               Ser.Put_Line ("[I219] ABORT: CTRL=0xFFFFFFFF (device offline/unpowered)");
               return;
            end if;
         end;
      end if;

      --  Preserve any UEFI/firmware-populated MAC in RAL0/RAH0 across reset
      Pre_RAL_Val := Read_Reg (REG_RAL0);
      Pre_RAH_Val := Read_Reg (REG_RAH0);

      --  1. Mask all interrupts & reset/quiesce controller
      --     On Intel I219-LM (PCH/CSME), issuing CTRL.RST and immediately
      --     reading MMIO can stall the IOSF/PCIe bus permanently; instead
      --     quiesce RX/TX cleanly in place while preserving UEFI PHY state.
      Write_Reg (REG_IMC, 16#FFFF_FFFF#);
      if Is_I219 then
         Ser.Put_Line ("[I219] 3: Quiescing RX/TX (skipping CTRL.RST for PCH safety)...");
         Write_Reg (REG_RCTL, 0);
         Write_Reg (REG_TCTL, 0);
         Write_Reg (REG_RXDCTL, Read_Reg (REG_RXDCTL) and not RXDCTL_ENABLE);
         Write_Reg (REG_TXDCTL, Read_Reg (REG_TXDCTL) and not TXDCTL_ENABLE);
         Memory_Fence;
         Ser.Put_Line ("[I219] 4: Quiesce complete, setting SLU + MAC...");
      else
         Write_Reg (REG_CTRL, Read_Reg (REG_CTRL) or CTRL_RST);
         for Spin in 1 .. 20_000 loop
            pragma Unreferenced (Spin);
            exit when (Read_Reg (REG_CTRL) and CTRL_RST) = 0;
            CPU_Pause;
         end loop;
      end if;

      --  2. Disable interrupts, configure Interrupt Throttling Moderation (ITR),
      --     and assert Link Up (SLU; plus ASDE on legacy 8254x)
      Write_Reg (REG_IMC, 16#FFFF_FFFF#);
      Discard := Read_Reg (REG_ICR);
      pragma Unreferenced (Discard);
      Write_Reg (REG_ITR, 0);
      if Is_I219 then
         Write_Reg (REG_CTRL_EXT, Read_Reg (REG_CTRL_EXT) or CTRL_EXT_DRV_LOAD);
         Write_Reg (REG_CTRL, Read_Reg (REG_CTRL) or CTRL_SLU or CTRL_RFCE or CTRL_TFCE);
         Power_Up_I219_PHY;
         Discard := Read_Reg (REG_STATUS);
      else
         Write_Reg (REG_CTRL, Read_Reg (REG_CTRL) or CTRL_SLU or CTRL_ASDE);
      end if;

      --  3. Discover 6-byte hardware MAC address via RAL0/RAH0, pre-reset copy,
      --     or EEPROM EERD (8254x only)
      RAL_Val := Read_Reg (REG_RAL0);
      RAH_Val := Read_Reg (REG_RAH0);
      if (RAL_Val = 0 and then (RAH_Val and 16#FFFF#) = 0)
        and then (Pre_RAL_Val /= 0 or else (Pre_RAH_Val and 16#FFFF#) /= 0)
      then
         RAL_Val := Pre_RAL_Val;
         RAH_Val := Pre_RAH_Val;
      end if;

      if RAL_Val /= 0 or else (RAH_Val and 16#FFFF#) /= 0 then
         MAC_Out (1) := Byte (RAL_Val and 16#FF#);
         MAC_Out (2) := Byte (Shift_Right (RAL_Val, 8) and 16#FF#);
         MAC_Out (3) := Byte (Shift_Right (RAL_Val, 16) and 16#FF#);
         MAC_Out (4) := Byte (Shift_Right (RAL_Val, 24) and 16#FF#);
         MAC_Out (5) := Byte (RAH_Val and 16#FF#);
         MAC_Out (6) := Byte (Shift_Right (RAH_Val, 8) and 16#FF#);
      elsif not Is_I219 then
         Read_EEPROM_Word (0, W0, Ok0);
         Read_EEPROM_Word (1, W1, Ok1);
         Read_EEPROM_Word (2, W2, Ok2);
         if Ok0 and then Ok1 and then Ok2 then
            MAC_Out (1) := Byte (W0 and 16#FF#);
            MAC_Out (2) := Byte (Shift_Right (W0, 8) and 16#FF#);
            MAC_Out (3) := Byte (W1 and 16#FF#);
            MAC_Out (4) := Byte (Shift_Right (W1, 8) and 16#FF#);
            MAC_Out (5) := Byte (W2 and 16#FF#);
            MAC_Out (6) := Byte (Shift_Right (W2, 8) and 16#FF#);
         else
            MAC_Out := (16#52#, 16#54#, 16#00#, 16#12#, 16#34#, 16#57#);
         end if;
      else
         MAC_Out := (16#52#, 16#54#, 16#00#, 16#12#, 16#34#, 16#57#);
      end if;

      Write_Reg
        (REG_RAL0,
         Unsigned_32 (MAC_Out (1))
         or Shift_Left (Unsigned_32 (MAC_Out (2)), 8)
         or Shift_Left (Unsigned_32 (MAC_Out (3)), 16)
         or Shift_Left (Unsigned_32 (MAC_Out (4)), 24));
      Write_Reg
        (REG_RAH0,
         16#8000_0000#
         or Unsigned_32 (MAC_Out (5))
         or Shift_Left (Unsigned_32 (MAC_Out (6)), 8));

      for M in Unsigned_64 range 0 .. 127 loop
         Write_Reg (REG_MTA + M * 4, 0);
      end loop;

      --  4. Initialize 32-Descriptor RX DMA Ring
      for I in Desc_Index loop
         RX_Bufs (I) := (others => 0);
         RX_Ring (I) :=
           (Buffer_Addr => Phys_Of (RX_Bufs (I)(1)'Address),
            Length      => 0,
            Checksum    => 0,
            Status      => 0,
            Errors      => 0,
            Special     => 0);
      end loop;
      RX_Cur  := 0;
      RX_Phys := Phys_Of (RX_Ring (0)'Address);
      if Is_I219 then
         Write_Reg (REG_RFCTL, 0);
      end if;
      Write_Reg (REG_RDBAL, Unsigned_32 (RX_Phys and 16#FFFF_FFFF#));
      Write_Reg (REG_RDBAH, Unsigned_32 (Shift_Right (RX_Phys, 32)));
      Write_Reg (REG_RDLEN, Unsigned_32 (Num_Desc * 16));
      Write_Reg (REG_RDH, 0);
      Write_Reg (REG_RDT, 0);
      if Is_I219 then
         Write_Reg (REG_RXDCTL, Read_Reg (REG_RXDCTL) or RXDCTL_ENABLE);
         for Spin in 1 .. 10_000 loop
            pragma Unreferenced (Spin);
            exit when (Read_Reg (REG_RXDCTL) and RXDCTL_ENABLE) /= 0;
            CPU_Pause;
         end loop;
      end if;
      Memory_Fence;
      if Is_I219 then
         Ser.Put_Line ("[I219] 5: Setting up RX DMA ring...");
      end if;
      Write_Reg
        (REG_RCTL,
         RCTL_EN or RCTL_SBP or RCTL_UPE or RCTL_MPE or RCTL_BAM or RCTL_SECRC);
      Memory_Fence;
      Write_Reg (REG_RDT, Unsigned_32 (Num_Desc - 1));

      --  5. Initialize 32-Descriptor TX DMA Ring
      for I in Desc_Index loop
         TX_Bufs (I) := (others => 0);
         TX_Ring (I) :=
           (Buffer_Addr => Phys_Of (TX_Bufs (I)(1)'Address),
            Length      => 0,
            CSO         => 0,
            CMD         => 0,
            Status      => DESC_STAT_DD,
            CSS         => 0,
            Special     => 0);
      end loop;
      TX_Cur  := 0;
      TX_Phys := Phys_Of (TX_Ring (0)'Address);
      if Is_I219 then
         Ser.Put_Line ("[I219] 6: Setting up TX DMA ring...");
      end if;
      Write_Reg (REG_TDBAL, Unsigned_32 (TX_Phys and 16#FFFF_FFFF#));
      Write_Reg (REG_TDBAH, Unsigned_32 (Shift_Right (TX_Phys, 32)));
      Write_Reg (REG_TDLEN, Unsigned_32 (Num_Desc * 16));
      Write_Reg (REG_TDH, 0);
      Write_Reg (REG_TDT, 0);
      Write_Reg (REG_TIPG, 16#0060_200A#);
      if Is_I219 then
         Write_Reg (REG_TARC0, Read_Reg (REG_TARC0) or TARC0_EN);
         Write_Reg (REG_TXDCTL, Read_Reg (REG_TXDCTL) or TXDCTL_ENABLE);
      end if;
      Write_Reg (REG_TCTL, TCTL_EN or TCTL_PSP or TCTL_CT_15 or TCTL_COLD_FULL);

      Memory_Fence;
      if Is_I219 then
         Ser.Put_Line ("[I219] 7: Ready!");
      end if;
      Driver_Up := True;
      Success   := True;
   end Init_Intel_E1000;

   procedure E1000_Poll_Receive_Frame
     (Frame_Out : out Byte_Array;
      Frame_Len : out Natural;
      Received  : out Boolean)
   is
      St  : Unsigned_8;
      Len : Natural;
      Old : Desc_Index;
   begin
      Frame_Out := (others => 0);
      Frame_Len := 0;
      Received  := False;

      if not Driver_Up then
         return;
      end if;

      Memory_Fence;
      St := RX_Ring (RX_Cur).Status;
      if (St and DESC_STAT_DD) = 0 then
         return;
      end if;

      Len := Natural (RX_Ring (RX_Cur).Length);
      if Len > Frame_Out'Length then
         Len := Frame_Out'Length;
      end if;
      if Len > Max_Eth_Frame_Size then
         Len := Max_Eth_Frame_Size;
      end if;

      if Len > 0 and then RX_Ring (RX_Cur).Errors = 0 then
         for I in 0 .. Len - 1 loop
            Frame_Out (Frame_Out'First + I) := RX_Bufs (RX_Cur)(1 + I);
         end loop;
         Frame_Len := Len;
         Received  := True;
         RX_Count  := RX_Count + 1;
      end if;

      for I in 1 .. Len loop
         RX_Bufs (RX_Cur)(I) := 0;
      end loop;
      RX_Ring (RX_Cur).Status := 0;
      RX_Ring (RX_Cur).Errors := 0;
      Old    := RX_Cur;
      RX_Cur := (RX_Cur + 1) mod Num_Desc;
      Memory_Fence;
      Write_Reg (REG_RDT, Unsigned_32 (Old));
   end E1000_Poll_Receive_Frame;

   procedure Submit_TX_Slot (Frame_Len : Positive; Sent_OK : out Boolean) is
      Actual_Len : Natural;
      Wire_Len   : Natural;
   begin
      Sent_OK := False;
      Actual_Len := (if Frame_Len > Max_Eth_Frame_Size then Max_Eth_Frame_Size else Frame_Len);
      Wire_Len   := (if Actual_Len < 60 then 60 else Actual_Len);
      if Actual_Len < Wire_Len then
         for I in Actual_Len + 1 .. Wire_Len loop
            TX_Bufs (TX_Cur)(I) := 0;
         end loop;
      end if;

      TX_Ring (TX_Cur).Length := Unsigned_16 (Wire_Len);
      TX_Ring (TX_Cur).CMD    := TX_CMD_EOP or TX_CMD_IFCS or TX_CMD_RS;
      TX_Ring (TX_Cur).Status := 0;
      Memory_Fence;

      TX_Cur := (TX_Cur + 1) mod Num_Desc;
      Write_Reg (REG_TDT, Unsigned_32 (TX_Cur));
      TX_Count := TX_Count + 1;
      Sent_OK  := True;
   end Submit_TX_Slot;

   procedure E1000_Transmit_Frame
     (Frame_In  : Byte_Array;
      Frame_Len : Positive;
      Sent_OK   : out Boolean)
   is
      Actual_Len : Natural;
   begin
      Sent_OK := False;
      if not Driver_Up or else Frame_Len > Frame_In'Length then
         return;
      end if;

      Memory_Fence;
      if (TX_Ring (TX_Cur).Status and DESC_STAT_DD) = 0 then
         TX_Full_Drops := TX_Full_Drops + 1;
         return;
      end if;

      Actual_Len := (if Frame_Len > Max_Eth_Frame_Size then Max_Eth_Frame_Size else Frame_Len);
      for I in 0 .. Actual_Len - 1 loop
         TX_Bufs (TX_Cur)(1 + I) := Frame_In (Frame_In'First + I);
      end loop;

      Submit_TX_Slot (Actual_Len, Sent_OK);
   end E1000_Transmit_Frame;

   function Get_HW_RX_Queue_Count return Positive is
   begin
      --  Intel 8254x / I219-LM (e1000/e1000e) initializes 1 hardware RX ring.
      --  Future multi-queue RSS drivers (ixgbe/i40e/mlx5) return actual count.
      return 1;
   end Get_HW_RX_Queue_Count;

   procedure E1000_Dump_Status_If_Changed is
      ST    : Unsigned_32;
      LU    : Unsigned_32;
      RDH   : Unsigned_32;
      RDT   : Unsigned_32;
      TDH   : Unsigned_32;
      TDT   : Unsigned_32;
      TPR   : Unsigned_32;
      GPRC  : Unsigned_32;
      MPC   : Unsigned_32;
      TPT   : Unsigned_32;
      BMSR  : Unsigned_16 := 0;
      Ok    : Boolean := False;
   begin
      if not Driver_Up or else Dump_Count >= 2 then
         return;
      end if;
      ST   := Read_Reg (REG_STATUS);
      LU   := ST and 16#02#;
      RDH  := Read_Reg (REG_RDH);
      RDT  := Read_Reg (REG_RDT);
      TDH  := Read_Reg (REG_TDH);
      TDT  := Read_Reg (REG_TDT);
      TPR  := Read_Reg (REG_TPR);
      GPRC := Read_Reg (REG_GPRC);
      MPC  := Read_Reg (REG_MPC);
      TPT  := Read_Reg (REG_TPT);

      --  Double-read BMSR (latched-low link status bit 2)
      MDIC_Read (2, 1, BMSR, Ok);
      MDIC_Read (2, 1, BMSR, Ok);

      if Dump_Count < 2
        or else LU /= Last_ST_LU
        or else RDH /= Last_RDH
        or else TDH /= Last_TDH
        or else RX_Count /= Last_RX_Cnt
        or else TX_Count /= Last_TX_Cnt
      then
         Last_ST_LU  := LU;
         Last_RDH    := RDH;
         Last_TDH    := TDH;
         Last_RX_Cnt := RX_Count;
         Last_TX_Cnt := TX_Count;
         Dump_Count  := Dump_Count + 1;

         declare
            LPA_Now : Unsigned_16 := 0;
            GS_Now  : Unsigned_16 := 0;
         begin
            MDIC_Read (2, 5, LPA_Now, Ok);
            MDIC_Read (2, 10, GS_Now, Ok);

            Ser.Put_String ("[NIC ] ST=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (ST));
            Ser.Put_String (" LU=");
            Ser.Put_U64 (NakedCore.Word_64 (Shift_Right (LU, 1)));
            Ser.Put_String (" BMSR=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (BMSR));
            Ser.Put_String (" LPA=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (LPA_Now));
            Ser.Put_String (" 1GS=");
            Ser.Put_Hex_64 (NakedCore.Word_64 (GS_Now));
            Ser.New_Line;
         end;
         Ser.Put_String ("[CNT ] RDH=");
         Ser.Put_U64 (NakedCore.Word_64 (RDH));
         Ser.Put_String (" RDT=");
         Ser.Put_U64 (NakedCore.Word_64 (RDT));
         Ser.Put_String (" TDH=");
         Ser.Put_U64 (NakedCore.Word_64 (TDH));
         Ser.Put_String (" TDT=");
         Ser.Put_U64 (NakedCore.Word_64 (TDT));
         Ser.Put_String (" TPR=");
         Ser.Put_U64 (NakedCore.Word_64 (TPR));
         Ser.Put_String (" GPRC=");
         Ser.Put_U64 (NakedCore.Word_64 (GPRC));
         Ser.Put_String (" MPC=");
         Ser.Put_U64 (NakedCore.Word_64 (MPC));
         Ser.Put_String (" TPT=");
         Ser.Put_U64 (NakedCore.Word_64 (TPT));
         Ser.Put_String (" RX=");
         Ser.Put_U64 (NakedCore.Word_64 (RX_Count));
         Ser.Put_String (" TX=");
         Ser.Put_U64 (NakedCore.Word_64 (TX_Count));
         Ser.New_Line;
      end if;
   end E1000_Dump_Status_If_Changed;


   Telem_Buf : String (1 .. 512) := (others => ' ');
   Telem_Len : Natural := 0;

   procedure App_S (B : in out String; P : in out Natural; S : String) is
   begin
      for I in S'Range loop
         exit when P >= B'Last;
         P := P + 1;
         B (P) := S (I);
      end loop;
   end App_S;

   procedure App_U (B : in out String; P : in out Natural; V : Unsigned_64) is
      Tmp : String (1 .. 20);
      Idx : Natural := 0;
      Cur : Unsigned_64 := V;
   begin
      if Cur = 0 then
         App_S (B, P, "0");
         return;
      end if;
      while Cur > 0 and then Idx < Tmp'Last loop
         Idx := Idx + 1;
         Tmp (Idx) := Character'Val (Character'Pos ('0') + Natural (Cur mod 10));
         Cur := Cur / 10;
      end loop;
      for I in reverse 1 .. Idx loop
         App_S (B, P, (1 => Tmp (I)));
      end loop;
   end App_U;

   procedure Set_Telemetry_Summary (Text : String) is
      N : constant Natural := Natural'Min (Text'Length, Telem_Buf'Length);
   begin
      for I in 1 .. N loop
         Telem_Buf (I) := Text (Text'First + I - 1);
      end loop;
      Telem_Len := N;
   end Set_Telemetry_Summary;

   procedure Format_NIC_Telemetry (Buf : out String; Last : out Natural) is
      ST, LU, RDH, RDT, TDH, TDT, GPRC, MPC, TPT : Unsigned_32 := 0;
   begin
      Buf  := (others => ' ');
      Last := 0;
      if not Driver_Up then
         App_S (Buf, Last, "[NIC  ] down");
         return;
      end if;
      ST   := Read_Reg (REG_STATUS);
      LU   := Shift_Right (ST and 16#02#, 1);
      RDH  := Read_Reg (REG_RDH);
      RDT  := Read_Reg (REG_RDT);
      TDH  := Read_Reg (REG_TDH);
      TDT  := Read_Reg (REG_TDT);
      GPRC := Read_Reg (REG_GPRC);
      MPC  := Read_Reg (REG_MPC);
      TPT  := Read_Reg (REG_TPT);
      App_S (Buf, Last, "[NIC  ] id=");
      App_U (Buf, Last, Unsigned_64 (PCI_VID_Saved));
      App_S (Buf, Last, ":");
      App_U (Buf, Last, Unsigned_64 (PCI_DID_Saved));
      App_S (Buf, Last, " LU=");          App_U (Buf, Last, Unsigned_64 (LU));
      App_S (Buf, Last, " RDH=");           App_U (Buf, Last, Unsigned_64 (RDH));
      App_S (Buf, Last, " RDT=");           App_U (Buf, Last, Unsigned_64 (RDT));
      App_S (Buf, Last, " TDH=");           App_U (Buf, Last, Unsigned_64 (TDH));
      App_S (Buf, Last, " TDT=");           App_U (Buf, Last, Unsigned_64 (TDT));
      App_S (Buf, Last, " GPRC=");          App_U (Buf, Last, Unsigned_64 (GPRC));
      App_S (Buf, Last, " TPT=");           App_U (Buf, Last, Unsigned_64 (TPT));
      App_S (Buf, Last, " MPC=");           App_U (Buf, Last, Unsigned_64 (MPC));
      App_S (Buf, Last, " RX=");            App_U (Buf, Last, RX_Count);
      App_S (Buf, Last, " TX=");            App_U (Buf, Last, TX_Count);
      App_S (Buf, Last, " TXD=");           App_U (Buf, Last, TX_Full_Drops);
   end Format_NIC_Telemetry;

   procedure E1000_Print_Telemetry is
      Line : String (1 .. 160);
      L    : Natural;
   begin
      Format_NIC_Telemetry (Line, L);
      if L > 0 then
         Ser.Put_Line (Line (1 .. L));
      end if;
   end E1000_Print_Telemetry;

   procedure Force_PCI_Power_D0 (Dev : PCI.PCI_Device_Info) is
      Cap_Ptr : Unsigned_8 := PCI.Config_Read_8 (Dev.Bus, Dev.Slot, Dev.Func, 16#34#);
      Seen    : Natural := 0;
   begin
      Cap_Ptr := Cap_Ptr and 16#FC#;
      while Cap_Ptr /= 0 and then Seen < 48 loop
         declare
            Cap_ID : constant Unsigned_8 :=
              PCI.Config_Read_8 (Dev.Bus, Dev.Slot, Dev.Func, Cap_Ptr);
         begin
            if Cap_ID = 16#01# then
               declare
                  PMCSR : Unsigned_16 :=
                    PCI.Config_Read_16 (Dev.Bus, Dev.Slot, Dev.Func, Cap_Ptr + 4);
               begin
                  if (PMCSR and 16#0003#) /= 0 then
                     PMCSR := PMCSR and not Unsigned_16'(16#0003#);
                     PCI.Config_Write_16 (Dev.Bus, Dev.Slot, Dev.Func, Cap_Ptr + 4, PMCSR);
                     for Spin in 1 .. 100_000 loop
                        pragma Unreferenced (Spin);
                        CPU_Pause;
                     end loop;
                  end if;
               end;
               return;
            end if;
            Cap_Ptr := PCI.Config_Read_8 (Dev.Bus, Dev.Slot, Dev.Func, Cap_Ptr + 1) and 16#FC#;
         end;
         Seen := Seen + 1;
      end loop;
   end Force_PCI_Power_D0;

   procedure Discover_And_Start
     (St       : out NakedQUIC_NIC_Adapter.QUIC_NIC_State;
      Local_IP : IPv4_Address;
      Mask     : IPv4_Address;
      Gateway  : IPv4_Address;
      Port     : Port_Number := NakedQUIC_NIC_Adapter.QUIC_Port;
      Status   : out NakedCore.Status_Code)
   is
      Devs  : PCI.PCI_Device_List;
      Count : PCI.PCI_Device_Count;
      MAC   : MAC_Address := Zero_MAC;
      Ok    : Boolean := False;
      Cfg   : Static_IPv4_Config;
   begin
      Status := NakedCore.Status_Not_Found;
      PCI.Enumerate_Bus (Devs, Count);
      for I in 1 .. Count loop
         if Devs (I).Present
           and then Devs (I).Vendor_ID = 16#8086#
           and then (Devs (I).Device_ID = 16#100E#
                     or else Devs (I).Device_ID = 16#100F#
                     or else Devs (I).Device_ID = 16#1004#
                     or else Devs (I).Device_ID = 16#10D3#
                     or else Devs (I).Device_ID = 16#0D4E#)
           and then Devs (I).MMIO_BAR /= 0
         then
            Ser.Put_Line ("[NakedWT] Intel e1000/I219-LM detected; enabling D0 + DMA...");
            Force_PCI_Power_D0 (Devs (I));
            PCI.Enable_Bus_Master_And_Space (Devs (I));
            PCI_VID_Saved := Devs (I).Vendor_ID;
            PCI_DID_Saved := Devs (I).Device_ID;
            Init_Intel_E1000
              (MMIO_Base => Devs (I).MMIO_BAR,
               MAC_Out   => MAC,
               Success   => Ok,
               Is_I219   => (Devs (I).Device_ID = 16#0D4E#));
            exit when Ok;
         end if;
      end loop;

      Cfg :=
        (Local_MAC   => MAC,
         Local_IP    => Local_IP,
         Subnet_Mask => Mask,
         Gateway_IP  => Gateway);

      if not Ok then
         St := (Cfg => Cfg, others => <>);
         return;
      end if;

      NakedQUIC_NIC_Adapter.Init (St, Cfg, Port, Status);
      if Status = NakedCore.Status_OK then
         Cached_Cfg   := Cfg;
         Cached_UDP   := St.UDP_State;
         Cached_Ready := True;
      end if;
   end Discover_And_Start;

   procedure Poll_RX
     (St        : in out NakedQUIC_NIC_Adapter.QUIC_NIC_State;
      Port      : Port_Number := NakedQUIC_NIC_Adapter.QUIC_Port;
      Now_Ms    : Unsigned_64;
      RX_Frame  : out Frame_Buffer;
      QUIC_View : out UDP_Datagram_View;
      QUIC_MAC  : out MAC_Address;
      Has_QUIC  : out Boolean;
      Status    : out NakedCore.Status_Code)
   is
      RX_Len    : Natural := 0;
      TX_Frame  : Frame_Buffer := (others => 0);
      TX_Len    : Frame_Length := 0;
      Received  : Boolean := False;
      Has_Reply : Boolean := False;
      Sent_OK   : Boolean := False;
   begin
      RX_Frame  := (others => 0);
      QUIC_View := (others => <>);
      QUIC_MAC  := Zero_MAC;
      Has_QUIC  := False;
      Status    := NakedCore.Status_OK;

      if not Driver_Up then
         Status := NakedCore.Status_Not_Initialized;
         return;
      end if;

      E1000_Poll_Receive_Frame (RX_Frame, RX_Len, Received);
      if not Received or else RX_Len = 0 then
         return;
      end if;

      --  Lightweight live UDP :9443 telemetry responder (zero OS, zero scroll)
      if RX_Len >= 42
        and then RX_Frame (13) = 16#08# and then RX_Frame (14) = 16#00# -- IPv4
        and then RX_Frame (24) = 17                                      -- UDP
        and then Natural (RX_Frame (37)) * 256 + Natural (RX_Frame (38)) = Natural (Telemetry_Port)
      then
         declare
            Src_MAC : constant MAC_Address :=
              (RX_Frame (7), RX_Frame (8), RX_Frame (9),
               RX_Frame (10), RX_Frame (11), RX_Frame (12));
            Src_IP  : constant IPv4_Address :=
              (RX_Frame (27), RX_Frame (28), RX_Frame (29), RX_Frame (30));
            Src_P   : constant Port_Number :=
              Port_Number (Natural (RX_Frame (35)) * 256 + Natural (RX_Frame (36)));
            NIC_Ln  : String (1 .. 160);
            NIC_L   : Natural;
            Tot_L   : Natural;
         begin
            Format_NIC_Telemetry (NIC_Ln, NIC_L);
            Tot_L := Telem_Len + 1 + NIC_L;
            if Tot_L > 0 and then Tot_L <= 1200 then
               declare
                  Pay : NakedCore.Byte_Array (1 .. Tot_L);
                  Pos : Natural := 0;
               begin
                  for I in 1 .. Telem_Len loop
                     Pos := Pos + 1;
                     Pay (Pos) := NakedCore.Byte (Character'Pos (Telem_Buf (I)));
                  end loop;
                  Pos := Pos + 1;
                  Pay (Pos) := 10; -- LF
                  for I in 1 .. NIC_L loop
                     Pos := Pos + 1;
                     Pay (Pos) := NakedCore.Byte (Character'Pos (NIC_Ln (I)));
                  end loop;
                  NakedQUIC_NIC_Adapter.Build_QUIC_TX_Frame
                    (St        => St,
                     Dst_MAC   => Src_MAC,
                     Dst_IP    => Src_IP,
                     Src_Port  => Telemetry_Port,
                     Dst_Port  => Src_P,
                     Payload   => Pay,
                     Out_Frame => TX_Frame,
                     Out_Len   => TX_Len,
                     Status    => Status);
                  if Status = NakedCore.Status_OK and then TX_Len > 0 then
                     NakedCore.CPU.Spin_Lock (TX_Lock_Byte'Address);
                     E1000_Transmit_Frame (TX_Frame, TX_Len, Sent_OK);
                     NakedCore.CPU.Spin_Unlock (TX_Lock_Byte'Address);
                  end if;
               end;
            end if;
         end;
         return;
      end if;

      NakedQUIC_NIC_Adapter.Process_RX_Frame
        (St        => St,
         Port      => Port,
         In_Frame  => RX_Frame,
         In_Len    => RX_Len,
         Now_Ms    => Now_Ms,
         Out_Frame => TX_Frame,
         Out_Len   => TX_Len,
         Has_Reply => Has_Reply,
         QUIC_View => QUIC_View,
         QUIC_MAC  => QUIC_MAC,
         Has_QUIC  => Has_QUIC);

      if Has_QUIC then
         declare
            Slot : constant Natural := Natural (QUIC_View.Src_IP (4)) mod 16;
         begin
            NakedCore.CPU.Spin_Lock (TX_Lock_Byte'Address);
            MAC_Cache (Slot) := (Valid => True, IP => QUIC_View.Src_IP, MAC => QUIC_MAC);
            NakedCore.CPU.Spin_Unlock (TX_Lock_Byte'Address);
         end;
      end if;

      if Has_Reply and then TX_Len > 0 then
         NakedCore.CPU.Spin_Lock (TX_Lock_Byte'Address);
         E1000_Transmit_Frame (TX_Frame, TX_Len, Sent_OK);
         NakedCore.CPU.Spin_Unlock (TX_Lock_Byte'Address);
         if not Sent_OK then
            Status := NakedCore.Status_Would_Block;
         end if;
      end if;
   end Poll_RX;

   procedure Send_QUIC
     (St       : in out NakedQUIC_NIC_Adapter.QUIC_NIC_State;
      Dst_MAC  : MAC_Address;
      Dst_IP   : IPv4_Address;
      Src_Port : Port_Number;
      Dst_Port : Port_Number;
      Payload  : NakedCore.Byte_Array;
      Status   : out NakedCore.Status_Code)
   is
      TX_Len   : Frame_Length := 0;
      Sent_OK  : Boolean := False;
   begin
      if not Driver_Up then
         Status := NakedCore.Status_Not_Initialized;
         return;
      end if;

      NakedCore.CPU.Spin_Lock (TX_Lock_Byte'Address);
      Memory_Fence;
      if (TX_Ring (TX_Cur).Status and DESC_STAT_DD) = 0 then
         TX_Full_Drops := TX_Full_Drops + 1;
         NakedCore.CPU.Spin_Unlock (TX_Lock_Byte'Address);
         Status := NakedCore.Status_Would_Block;
         return;
      end if;

      declare
         --  Zero-copy TX: build directly into the active DMA ring slot.
         pragma Compile_Time_Error
           (Max_Frame_Bytes > 2048, "DMA Packet_Buf smaller than Max_Frame_Bytes");
         Slot_View : Frame_Buffer
           with Import, Address => TX_Bufs (TX_Cur)(1)'Address;
      begin
         NakedQUIC_NIC_Adapter.Build_QUIC_TX_Frame
           (St        => St,
            Dst_MAC   => Dst_MAC,
            Dst_IP    => Dst_IP,
            Src_Port  => Src_Port,
            Dst_Port  => Dst_Port,
            Payload   => Payload,
            Out_Frame => Slot_View,
            Out_Len   => TX_Len,
            Status    => Status);

         if Status = NakedCore.Status_OK and then TX_Len > 0 then
            Submit_TX_Slot (TX_Len, Sent_OK);
            if not Sent_OK then
               Status := NakedCore.Status_Would_Block;
            end if;
         end if;
      end;
      NakedCore.CPU.Spin_Unlock (TX_Lock_Byte'Address);
   end Send_QUIC;

   procedure Send_QUIC_SMP
     (Dst_IP   : IPv4_Address;
      Src_Port : Port_Number;
      Dst_Port : Port_Number;
      Payload  : NakedCore.Byte_Array;
      Status   : out NakedCore.Status_Code)
   is
      TX_Len   : Frame_Length := 0;
      Sent_OK  : Boolean := False;
      Dst_MAC  : MAC_Address := Broadcast_MAC;
      Slot     : constant Natural := Natural (Dst_IP (4)) mod 16;
   begin
      if not Cached_Ready or else not Driver_Up then
         Status := NakedCore.Status_Not_Initialized;
         return;
      end if;

      NakedCore.CPU.Spin_Lock (TX_Lock_Byte'Address);
      Memory_Fence;
      if (TX_Ring (TX_Cur).Status and DESC_STAT_DD) = 0 then
         TX_Full_Drops := TX_Full_Drops + 1;
         NakedCore.CPU.Spin_Unlock (TX_Lock_Byte'Address);
         Status := NakedCore.Status_Would_Block;
         return;
      end if;

      if MAC_Cache (Slot).Valid and then MAC_Cache (Slot).IP = Dst_IP then
         Dst_MAC := MAC_Cache (Slot).MAC;
      else
         for I in MAC_Cache'Range loop
            if MAC_Cache (I).Valid then
               Dst_MAC := MAC_Cache (I).MAC;
               exit;
            end if;
         end loop;
      end if;

      declare
         --  Zero-copy TX: build directly into the active DMA ring slot.
         pragma Compile_Time_Error
           (Max_Frame_Bytes > 2048, "DMA Packet_Buf smaller than Max_Frame_Bytes");
         Slot_View : Frame_Buffer
           with Import, Address => TX_Bufs (TX_Cur)(1)'Address;
      begin
         Build_Datagram_Frame
           (Tbl       => Cached_UDP,
            Cfg       => Cached_Cfg,
            Dst_MAC   => Dst_MAC,
            Dst_IP    => Dst_IP,
            Src_Port  => Src_Port,
            Dst_Port  => Dst_Port,
            Payload   => Payload,
            Out_Frame => Slot_View,
            Out_Len   => TX_Len,
            Status    => Status);

         if Status = NakedCore.Status_OK and then TX_Len > 0 then
            Submit_TX_Slot (TX_Len, Sent_OK);
            if not Sent_OK then
               Status := NakedCore.Status_Would_Block;
            end if;
         end if;
      end;
      NakedCore.CPU.Spin_Unlock (TX_Lock_Byte'Address);
   end Send_QUIC_SMP;

end NakedQUIC_E1000;
