# Included via -DCMAKE_PROJECT_INCLUDE from mayhem/build.sh. MiKTeX runs its own build-time
# translators (c4p, tangle, ...) during the build; their benign UB must not halt the build, and
# they never see fuzz input. At the end of configure, strip sanitizers/coverage from every target
# defined under BuildUtilities/ — the fuzzed programs and libraries stay fully instrumented.
if(NOT MAYHEM_HOST_TOOLS_HOOKED)
  set(MAYHEM_HOST_TOOLS_HOOKED ON)
  function(mayhem_collect_targets dir out)
    get_property(_t DIRECTORY "${dir}" PROPERTY BUILDSYSTEM_TARGETS)
    get_property(_s DIRECTORY "${dir}" PROPERTY SUBDIRECTORIES)
    foreach(_d IN LISTS _s)
      mayhem_collect_targets("${_d}" _sub)
      list(APPEND _t ${_sub})
    endforeach()
    set(${out} ${_t} PARENT_SCOPE)
  endfunction()
  function(mayhem_unsanitize_host_tools)
    mayhem_collect_targets("${CMAKE_SOURCE_DIR}" _targets)
    foreach(_t IN LISTS _targets)
      get_target_property(_type ${_t} TYPE)
      get_target_property(_src ${_t} SOURCE_DIR)
      if(_type MATCHES "EXECUTABLE|LIBRARY" AND _src MATCHES "^${CMAKE_SOURCE_DIR}/BuildUtilities/")
        target_compile_options(${_t} PRIVATE -fno-sanitize=all -fno-sanitize-coverage=trace-pc-guard,trace-cmp,indirect-calls,pc-table,inline-8bit-counters)
      endif()
    endforeach()
  endfunction()
  # UBSan checks relaxed for single programs whose upstream code trips them on EVERY valid input,
  # so the halting UBSan build could not get past the first seed. ASan and all other UBSan checks
  # stay on for them. (target name -> checks; matched on the target's source directory)
  function(mayhem_relax_ubsan)
    mayhem_collect_targets("${CMAKE_SOURCE_DIR}" _targets)
    foreach(_t IN LISTS _targets)
      get_target_property(_type ${_t} TYPE)
      get_target_property(_src ${_t} SOURCE_DIR)
      if(NOT _type MATCHES "EXECUTABLE|LIBRARY")
        continue()
      endif()
      if(_src MATCHES "^${CMAKE_SOURCE_DIR}/Programs/DviWare/dvipdfm-x(/|$)")
        # pdfdev.c:1549 applies a zero offset to a NULL pointer; dvi.c:306 left-shifts negative values
        target_compile_options(${_t} PRIVATE -fno-sanitize=pointer-overflow,shift-base)
      elseif(_src MATCHES "^${CMAKE_SOURCE_DIR}/Programs/DviWare/dvipng(/|$)")
        # misc.c:710 left-shifts negative DVI values
        target_compile_options(${_t} PRIVATE -fno-sanitize=shift-base)
      elseif(_src MATCHES "^${CMAKE_SOURCE_DIR}/Libraries/3rd/xpdf(/|$)")
        # XRef.cc:1248 loads an uninitialised CryptAlgorithm enum for every unencrypted PDF
        target_compile_options(${_t} PRIVATE -fno-sanitize=enum)
      elseif(_t STREQUAL "miktex-ttf2afm")
        # ttf2afm.c:189 left-shifts negative fixed-point values
        target_compile_options(${_t} PRIVATE -fno-sanitize=shift-base)
      endif()
    endforeach()
  endfunction()
  cmake_language(DEFER DIRECTORY "${CMAKE_SOURCE_DIR}" CALL mayhem_relax_ubsan)
  cmake_language(DEFER DIRECTORY "${CMAKE_SOURCE_DIR}" CALL mayhem_unsanitize_host_tools)
endif()
