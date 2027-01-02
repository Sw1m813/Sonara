cmake_minimum_required(VERSION 3.22.1)
project(sonara_tv_qjs C)

set(SONARA_NATIVE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../../packages/sonara_native")

add_library(sonara_tv_qjs SHARED
    sonara_tv_qjs.c
    "${SONARA_NATIVE_DIR}/quickjs/quickjs-amalgam.c"
)

target_include_directories(sonara_tv_qjs PRIVATE
    "${SONARA_NATIVE_DIR}"
    "${SONARA_NATIVE_DIR}/quickjs"
)

target_compile_definitions(sonara_tv_qjs PRIVATE
    _GNU_SOURCE
)

target_compile_options(sonara_tv_qjs PRIVATE
    -O2
    -Wno-unused-parameter
    -Wno-sign-compare
    -Wno-implicit-fallthrough
    -Wno-missing-field-initializers
)

target_link_libraries(sonara_tv_qjs
    log
    m
)
