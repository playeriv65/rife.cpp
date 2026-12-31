# Writes the commit that is built into OUT, a C++ file, at every build: cmake -DSOURCE=... -DOUT=... -P commit.cmake
# "-dirty" behind it: with changes that are in no commit. RIFE_COMMIT in the environment names it for a copy without git's folder
set(commit "$ENV{RIFE_COMMIT}")
if(NOT commit)
  execute_process(COMMAND git -C ${SOURCE} describe --always --dirty --abbrev=7 --exclude=* OUTPUT_VARIABLE commit ERROR_QUIET OUTPUT_STRIP_TRAILING_WHITESPACE)
endif()
file(CONFIGURE OUTPUT ${OUT} CONTENT "extern const char* const kCommit;\nconst char* const kCommit = \"@commit@\";\n" @ONLY) # keeps its time if nothing changed
