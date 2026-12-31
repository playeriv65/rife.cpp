# What the build needs from elsewhere, checked by its hash. A build without network names each of these by a variable of CMake or, as Gradle and pip pass it on, of
# the environment (docs/building.md)
function(rife_download name url sha256 out) # unpacks an archive into the build directory
  set(dir ${CMAKE_BINARY_DIR}/_downloads/${name})
  if(NOT EXISTS ${dir})
    get_filename_component(file ${url} NAME)
    message(STATUS "Downloading ${url}")
    file(DOWNLOAD ${url} ${dir}.part/${file} EXPECTED_HASH SHA256=${sha256} TLS_VERIFY ON)
    file(ARCHIVE_EXTRACT INPUT ${dir}.part/${file} DESTINATION ${dir}.part)
    file(REMOVE ${dir}.part/${file})
    file(RENAME ${dir}.part ${dir})
  endif()
  set(${out} ${dir} PARENT_SCOPE)
endfunction()
