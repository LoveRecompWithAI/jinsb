#ifndef KRW_VM_STATS_H
#define KRW_VM_STATS_H

#include <mach/mach.h>

typedef struct {
    uint64_t words[0x34];
} krw_vm_statistics64_data_t;

#define KRW_HOST_VM_INFO64_COUNT ((mach_msg_type_number_t)0x68)

_Static_assert(sizeof(krw_vm_statistics64_data_t) == 0x1a0,
               "iOS 27 HOST_VM_INFO64 layout must be 0x1a0 bytes");

#endif
