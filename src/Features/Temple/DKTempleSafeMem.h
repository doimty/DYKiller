// Adapted from TempleLab/DTempleSu (MIT). Copyright (c) 2026 TempleLab.
// Full license: legal/DTempleSu-MIT.txt.
#import <Foundation/Foundation.h>
#import <mach/mach.h>
#include <stdint.h>
#include <string.h>

// vm_region_64 可返回后面的 region；验证地址及整个区间，不能只看 protection。
static inline BOOL DKTempleRegion(const void *p, size_t length, vm_prot_t *protection) {
    uintptr_t requested = (uintptr_t)p;
    if (!requested || !length || length > UINTPTR_MAX - requested) return NO;
    vm_address_t region = requested;
    vm_size_t size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object = MACH_PORT_NULL;
    kern_return_t result = vm_region_64(mach_task_self(), &region, &size, VM_REGION_BASIC_INFO_64,
                                       (vm_region_info_t)&info, &count, &object);
    if (object != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), object);
    if (result != KERN_SUCCESS || requested < region || requested - region >= size
        || length > size - (requested - region) || !(info.protection & VM_PROT_READ)) return NO;
    if (protection) *protection = info.protection;
    return YES;
}

static inline BOOL DKTempleSafeReadableRange(const void *p, size_t length) {
    return DKTempleRegion(p, length, NULL);
}

static inline BOOL DKTempleSafeReadable(const void *p) {
    return DKTempleSafeReadableRange(p, 1);
}

static inline BOOL DKTempleSafeWrite(void *dst, const void *src, size_t length) {
    vm_prot_t protection;
    if (!src || !DKTempleRegion(dst, length, &protection)) return NO;
    // 不改变可执行页权限。dyld 元数据写入仍为实验功能，默认关闭。
    if (protection & VM_PROT_EXECUTE) return NO;
    vm_address_t first = (vm_address_t)dst & ~(vm_page_size - 1);
    vm_address_t last = ((vm_address_t)dst + length + vm_page_size - 1) & ~(vm_page_size - 1);
    if (last <= first) return NO;
    if (vm_protect(mach_task_self(), first, last - first, FALSE, protection | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) return NO;
    memcpy(dst, src, length);
    return vm_protect(mach_task_self(), first, last - first, FALSE, protection) == KERN_SUCCESS;
}
