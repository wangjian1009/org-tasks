cmake_minimum_required(VERSION 3.22.1)
project(org_tasks_harmony)

set(RUST_WORKSPACE_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../..")
set(RUST_MANIFEST "${RUST_WORKSPACE_ROOT}/Cargo.toml")
find_program(CARGO_EXECUTABLE cargo REQUIRED)

if(OHOS_ARCH STREQUAL "arm64-v8a")
  set(RUST_TARGET "aarch64-unknown-linux-ohos")
  set(RUST_LINKER "${OHOS_SDK_NATIVE}/llvm/bin/aarch64-unknown-linux-ohos-clang")
  set(RUST_SYSROOT "${OHOS_SDK_NATIVE}/sysroot")
  set(RUST_AR "${OHOS_SDK_NATIVE}/llvm/bin/llvm-ar")
  set(RUST_RANLIB "${OHOS_SDK_NATIVE}/llvm/bin/llvm-ranlib")
  set(RUST_TIME_SERVICE_LIB "${RUST_SYSROOT}/usr/lib/aarch64-linux-ohos/libtime_service_ndk.so")
else()
  message(FATAL_ERROR "Rust Harmony bridge currently supports only arm64-v8a; received ${OHOS_ARCH}")
endif()

string(TOUPPER "${RUST_TARGET}" RUST_TARGET_ENV)
string(REPLACE "-" "_" RUST_TARGET_ENV "${RUST_TARGET_ENV}")
string(REPLACE "-" "_" RUST_TARGET_ENV_LOWER "${RUST_TARGET}")
option(ORG_TASKS_LOKI_PRIVATE "编译私用调试接口" OFF)
set(RUST_TARGET_DIR "${RUST_WORKSPACE_ROOT}/target")
set(RUST_FEATURES --no-default-features)
if(ORG_TASKS_LOKI_PRIVATE)
  set(RUST_TARGET_DIR "${RUST_WORKSPACE_ROOT}/target/loki-private")
  list(APPEND RUST_FEATURES --features loki-private)
endif()
set(RUST_STATIC_LIBRARY "${RUST_TARGET_DIR}/${RUST_TARGET}/release/liborg_tasks_harmony.a")

# Rust 源码、清单和构建脚本的依赖由 Cargo 跟踪，避免文件增删触发 CMake 重新配置。
# 每次原生构建都检查 Cargo 增量状态；静态库未变化时不重新链接 bridge。
add_custom_target(org_tasks_rust_core
  BYPRODUCTS "${RUST_STATIC_LIBRARY}"
  COMMAND ${CMAKE_COMMAND} -E env
    "CARGO_TARGET_${RUST_TARGET_ENV}_LINKER=${RUST_LINKER}"
    "CC_${RUST_TARGET_ENV_LOWER}=${RUST_LINKER}"
    "CFLAGS_${RUST_TARGET_ENV_LOWER}=--sysroot=${RUST_SYSROOT}"
    "AR_${RUST_TARGET_ENV_LOWER}=${RUST_AR}"
    "RANLIB_${RUST_TARGET_ENV_LOWER}=${RUST_RANLIB}"
    ${CARGO_EXECUTABLE} build --manifest-path "${RUST_MANIFEST}" --package org-tasks-harmony
      --target-dir "${RUST_TARGET_DIR}" --target ${RUST_TARGET} --release ${RUST_FEATURES}
  WORKING_DIRECTORY "${RUST_WORKSPACE_ROOT}"
  COMMENT "编译 Rust Harmony 核心静态库"
  VERBATIM)

add_library(org_tasks_harmony SHARED napi_init.cpp)
if(ORG_TASKS_LOKI_PRIVATE)
  target_compile_definitions(org_tasks_harmony PRIVATE ORG_TASKS_LOKI_PRIVATE)
endif()
add_dependencies(org_tasks_harmony org_tasks_rust_core)
target_link_libraries(org_tasks_harmony PRIVATE "${RUST_STATIC_LIBRARY}" "${RUST_TIME_SERVICE_LIB}" libace_napi.z.so dl m)
