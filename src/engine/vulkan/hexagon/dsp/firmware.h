// What this program takes from the software on the DSP of the phone, and nothing more. Written for it from open sources; none of it comes from Qualcomm's SDK.
// docs/hexagon.md, "Open parts", has the version of each source.
#pragma once
#include <stddef.h>
#include <stdint.h>

// ------------------------------------------------------------------------------------------------------------------ threads
// Halide, src/runtime/mini_qurt.h (MIT): qurt_thread_attr_t with its defaults, create, join, qurt_hvx_lock and _unlock.
// lightforge-hvx, dsp/dsp_common.h (MIT): get_id, get_priority, get_units. ggml, ggml-hexagon/htp (MIT): the use of the futex and of get_units.
typedef unsigned qurt_thread_t;
typedef struct {
  char name[16];
  uint8_t partition, affinity;
  uint16_t priority;  // 1 is the highest
  uint8_t asid, bus_priority;
  uint16_t timetest_id;
  uint32_t stack_size;
  void* stack_addr;
  uint8_t more[64];  // zeros, in case the system's own is longer
} qurt_thread_attr_t;
#define QURT_THREAD_ATTR_DEFAULTS .affinity = 255, .bus_priority = 255, .timetest_id = 0xfffe
int qurt_thread_create(qurt_thread_t* thread, qurt_thread_attr_t* attr, void (*run)(void*), void* arg);
int qurt_thread_join(unsigned thread, int* status);
qurt_thread_t qurt_thread_get_id(void);
int qurt_thread_get_priority(qurt_thread_t thread);
int qurt_futex_wait(void* word, int value);  // sleeps while it has this value
int qurt_futex_wake(void* word, int threads);
#define QURT_HVX_MODE_128B 1
int qurt_hvx_lock(int mode);
int qurt_hvx_unlock(void);
int qurt_sysenv_get_max_hw_threads(unsigned* threads) __attribute__((weak));
uint64_t HAP_perf_qtimer_count_to_us(uint64_t ticks) __attribute__((weak));
void qurt_sleep(uint64_t us);
int qurt_hvx_get_units(void) __attribute__((weak));  // bits 8 to 15: units of 128 bytes

// ------------------------------------------------------------------------------------------------------------------ on-chip memory and the matrix unit
// lightforge-hvx, dsp/lfhvx_skel.c (MIT); the matrix unit: freesched, src/freehexagon_v81_hmx_skel.c (Apache-2.0)
typedef struct {
  uint64_t opaque[32];
} compute_res_attr_t;
int compute_resource_query_VTCM(unsigned client, unsigned* size, void* pages, unsigned* free, void* free_pages);
int compute_resource_attr_init(compute_res_attr_t* attr);
int compute_resource_attr_set_serialize(compute_res_attr_t* attr, uint8_t yes);
int compute_resource_attr_set_vtcm_param_v2(compute_res_attr_t* attr, unsigned size, unsigned min_page, unsigned min_size);
int compute_resource_attr_set_hmx_param(compute_res_attr_t* attr, uint8_t yes);
int compute_resource_attr_get_vtcm_ptr_v2(compute_res_attr_t* attr, void** at, unsigned* size);
unsigned compute_resource_acquire(compute_res_attr_t* attr, unsigned timeout_us);
int compute_resource_release(unsigned context);
int compute_resource_hmx_lock(unsigned context);
int compute_resource_hmx_unlock(unsigned context);

// The single-page interface used on the OnePlus 9 (kvark/npu, src/hexagon/program.rs).
#if __HVX_ARCH__ == 68
int compute_resource_attr_set_vtcm_param(compute_res_attr_t* attr, unsigned size, int single_page);
void* compute_resource_attr_get_vtcm_ptr(compute_res_attr_t* attr);
static inline void request_vtcm(compute_res_attr_t* a, unsigned size) { compute_resource_attr_set_vtcm_param(a, size, 1); }
static inline int get_vtcm(compute_res_attr_t* a, void** p, unsigned* size) {
  (void)size;
  *p = compute_resource_attr_get_vtcm_ptr(a);
  return !*p;
}
#else
static inline void request_vtcm(compute_res_attr_t* a, unsigned size) { compute_resource_attr_set_vtcm_param_v2(a, size, size, size); }
static inline int get_vtcm(compute_res_attr_t* a, void** p, unsigned* size) { return compute_resource_attr_get_vtcm_ptr_v2(a, p, size); }
#endif

// ------------------------------------------------------------------------------------------------------------------ clocks and power
// freesched, src/freehexagon_v81_hmx_skel.c (Apache-2.0): 120 bytes, the numbers of the types and the place of every field
enum { POWER_HVX = 2, POWER_APPTYPE = 3, POWER_DCVS_V3 = 12, POWER_HMX = 13 };
enum { POWER_COMPUTE_CLIENT = 4, POWER_CORNER_MAX = 255 };  // the second: oxe, npu/oxn/dsp/open_abi/resources.h (MIT)
typedef struct {
  uint8_t set, unused0[3], corners[3], unused1[13];  // corners: target, lowest and highest voltage level, which are the same here
} PowerCorners;
typedef struct {
  uint8_t type, unused0[7];
  union {
    uint8_t client;    // POWER_APPTYPE
    uint8_t power_up;  // POWER_HVX, POWER_HMX
    struct {
      uint8_t set_dcvs, dcvs, unused1[6];
      PowerCorners core, bus;
      uint8_t unused2[28], set_sleep_disable, sleep_disable;
    };
    uint64_t all[14];
  };
} PowerRequest;
_Static_assert(sizeof(PowerRequest) == 120 && offsetof(PowerRequest, core) == 0x10 && offsetof(PowerRequest, core.corners) == 0x14, "");
_Static_assert(offsetof(PowerRequest, bus) == 0x24 && offsetof(PowerRequest, bus.corners) == 0x28 && offsetof(PowerRequest, set_sleep_disable) == 0x54, "");
int HAP_power_set(void* client, PowerRequest* request);
// lean-infer, c/linfer_cdsp_skel.c (MIT); ggml calls it on v79 and later. Older firmware has none
void sysmon_set_dcvs_v3_protected_bus_corners(PowerRequest* request, int yes) __attribute__((weak));

// ------------------------------------------------------------------------------------------------------------------ memory of the host
// freesched, src/freehexagon_v81_tiled_skel.c (Apache-2.0). The second pair takes sizes above 2 GB; generations before v75 lack it
enum { HAP_PROT_READ = 1, HAP_PROT_WRITE = 2 };
void* HAP_mmap(void* addr, int size, int prot, int flags, int fd, long offset);
int HAP_munmap(void* addr, int size);
void* HAP_mmap2(void* addr, size_t size, int prot, int flags, int fd, long offset) __attribute__((weak));
int HAP_munmap2(void* addr, size_t size) __attribute__((weak));
