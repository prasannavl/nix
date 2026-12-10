# Explicit host IPv4 bindings; never wildcard or public.
{lib}: let
  octet = "([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])";
in
  lib.types.strMatching (
    "(127\\.0\\.0\\.1|10\\.${octet}\\.${octet}\\.${octet}"
    + "|172\\.(1[6-9]|2[0-9]|3[01])\\.${octet}\\.${octet}"
    + "|192\\.168\\.${octet}\\.${octet})"
  )
