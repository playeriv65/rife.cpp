# cmake -DNAMES=<a,b,...> -DFUNCTION=<name> -DINCLUDE=<unpack.h> -P, in the folder of the kernels <a>.spv, ...: compresses them together, as they are much alike, to a
# ninth of their size into kernels.cpp
string(REPLACE , ";" names ${NAMES})
set(at 0)
foreach(name IN LISTS names)
  file(SIZE ${name}.spv bytes)
  math(EXPR words "${bytes} / 4")
  string(APPEND entries "    {\"${name}\", ${at}, ${words}},\n")
  math(EXPR at "${at} + ${words}")
endforeach()
list(TRANSFORM names APPEND .spv)
execute_process(COMMAND ${CMAKE_COMMAND} -E cat ${names} OUTPUT_FILE kernels.bin COMMAND_ERROR_IS_FATAL ANY)
file(ARCHIVE_CREATE OUTPUT kernels.xz PATHS kernels.bin FORMAT raw COMPRESSION XZ COMPRESSION_LEVEL 9)
file(READ kernels.xz packed HEX)
string(REGEX REPLACE "(..)(..)(..)(..)" "0x\\1,0x\\2,0x\\3,0x\\4,\n" packed "${packed}") # its size is a multiple of 4
file(WRITE kernels.cpp "#include \"${INCLUDE}\"

static const uint8_t packed[] = {
${packed}};

static const std::vector<uint32_t>& code() {
  static const std::vector<uint32_t>& all = *new std::vector<uint32_t>(unpacked(packed, sizeof(packed), ${at})); // stays for threads that compile while the program ends
  return all;
}

const std::map<std::string, Spirv>& ${FUNCTION}() {
  static constexpr struct {
    const char* name;
    uint32_t at, words;
  } kKernels[] = {
${entries}  };
  static const std::map<std::string, Spirv> all = [] {
    std::map<std::string, Spirv> m;
    for (const auto& k : kKernels) m[k.name] = {code, k.at, k.words};
    return m;
  }();
  return all;
}
")
file(REMOVE kernels.bin kernels.xz)
