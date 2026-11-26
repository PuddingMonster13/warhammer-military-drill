"""Values from the Skaven friendly fire mod of the same author (MIT), generated from its source/cave.py:
the byte pattern of the unique_ui_id script function of the game (the battle script finds the offset of the id of
a unit with it) and its friendly fire cave (site pattern, code, table layout), which the battle script needs.
"""

P_SITE = '8B 55 6F 83 EA 01 0F 84 DF 00 00 00 83 EA 01 0F 84 BD 00 00 00 83 EA 01 74 09 83 FA 01 0F 85 DC 00 00 00 4C 8B 75 7F 4D 85 F6 74 30 48 8B B8 ?? ?? ?? ?? 48 85 FF 74 2D 49 8D 4E ?? 48 8B 01 FF 10 48 8B 57 ?? 48 8D 4F ?? 8B D8 FF 12 3B C3 75 14 F3 0F 59 35 ?? ?? ?? ?? 8B 7D 5F 4C 8B 75 67 E9 96 00 00 00 49 8B 95 ?? ?? ?? ?? 48 85 D2 74 E8 49 8B 46 ?? 48 8B 88 ?? ?? ?? ?? 8B 41 ?? 39 42 ?? 75 D5 48 8B 46 ?? 48 8B 88 ?? ?? ?? ?? 48 8B 41 ?? 48 8B 88 ?? ?? ?? ?? 48 8B 49 ?? E8 ?? ?? ?? ?? 83 7D 6F 04 8B 7D 5F 75 13 F3 0F 59 B0 ?? ?? ?? ?? F3 44 0F 59 88 ?? ?? ?? ?? EB 9D F3 0F 59 B0 ?? ?? ?? ?? F3 44 0F 59 88 ?? ?? ?? ?? EB 8A'
SITE_OFF = 132
P_UID = '48 8B F1 48 8B FA 48 8B CA E8 ?? ?? ?? ?? 48 8B CF 48 8B D8 E8 ?? ?? ?? ?? 48 8B 4E 08 8B 91 ?? ?? ?? ?? 48 8B CB E8 ?? ?? ?? ?? 48 8B 5C 24 30 B8 01 00 00 00'
UID_OFF = 31
CAVE_A = b'H\xb8'
CAVE_B = b'\x838\x00tNH\x85\xfftIH\x8dH\x10H\x8b\x11H\x85\xd2t=L9\xf2t\x06H\x83\xc1\x08\xeb\xed\x83x\x04\x00u\x1aH\x8d\x88\x00\x04\x00\x00H\x8b\x11H\x85\xd2t\x1dH9\xfat\x06H\x83\xc1\x08\xeb\xed\xff\x80@\x10\x00\x00H\xb8'
CAVE_C = b'\xff\xe0'
OFF_ENABLE = 0
OFF_ALL = 4
OFF_SHOOTERS = 16
OFF_BLOCKERS = 1024
MAX_SHOOTERS = 124
MAX_BLOCKERS = 382
