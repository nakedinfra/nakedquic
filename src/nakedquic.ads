pragma SPARK_Mode (On);

--  Root pure namespace package for NakedQUIC.
--
--  Architectural role:
--    * Anchors two strictly separated protocol layers under a common hierarchy:
--        1. Base verified UDP echo/control layer (NakedQUIC.Packet,
--           NakedQUIC.Session, NakedQUIC.Client, NakedQUIC.Server).
--        2. QUIC v1 / v2 + TLS 1.3 + QPACK + HTTP/3 layer (NakedQUIC.Protocol_Config,
--           NakedQUIC.VarInt, NakedQUIC.Header, NakedQUIC.Frame, NakedQUIC.Crypto,
--           NakedQUIC.TLS13, NakedQUIC.QPACK, NakedQUIC.HTTP3, NakedQUIC.Stream,
--           NakedQUIC.Recovery, NakedQUIC.Connection, NakedQUIC.Server_Engine, etc.)
--           over the thin native OS/crypto boundary (NakedQUIC.OS_FFI,
--           NakedQUIC.HW_Crypto).
--    * Carries aspect Pure so all pure child packages can elaborate without
--      runtime state or side effects.
package NakedQUIC with
  Pure
is
end NakedQUIC;
