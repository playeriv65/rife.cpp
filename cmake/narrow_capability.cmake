# cmake -DFILE=<embedded SPIR-V> -P: Slang declares UniformAndStorageBuffer16BitAccess (4434) for every storage buffer of fp16. No kernel has 16-bit values in a uniform
# buffer, so StorageBuffer16BitAccess (4433) is what they need, and all that some drivers have (Adreno).
file(READ ${FILE} code)
string(REGEX REPLACE "(0x00020011,[ \r\n]+)0x00001152" "\\10x00001151" code "${code}")
# Kernels with NO_FP16 compute nothing with 16 bits: values become fp16 where they are stored, for which StorageBuffer16BitAccess is enough. Slang declares
# Float16 (9) for the type alone.
if(FILE MATCHES "_fp32_only[.]h$")
  string(REGEX REPLACE "0x00020011,[ \r\n]+0x00000009,[ \r\n]*" "" code "${code}")
endif()
file(WRITE ${FILE} "${code}")
