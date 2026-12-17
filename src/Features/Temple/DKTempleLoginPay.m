// Adapted from TempleLab/DTempleSu d550fe26 (MIT). Copyright (c) 2026 TempleLab.
// Full license: legal/DTempleSu-MIT.txt. Integration changes: doimty, 2026-12-17.
// DKTempleLoginPay.m
// 来源注释还提及 DDAllInOne v19；DTempleSu 仓库只提供 TempleLab MIT 声明。
// 身份、cryptid 独立开关且默认关闭；只在主界面就绪后一次性安装。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <mach-o/dyld_images.h>
#import <mach-o/loader.h>
#import <mach/mach.h>
#include <dlfcn.h>
#include <string.h>
#import "DKTempleSafeMem.h"
#import "DKTempleLoginPay.h"


static NSString *DKTempleRealBundle(void) { return @"com.ss.iphone.ugc.Aweme"; }
static __unsafe_unretained NSBundle *gDKTempleMain;
static NSString *gDKTempleOriginalBundle;
static NSUInteger gDKTempleHookCount;
static int gDKTemplePatchedCryptids;
static void DKTempleLog(NSString *fmt, ...) {
    (void)fmt;
}

/* ---------- 可选 cryptid 内存兼容（实际登录效果未验证） ---------- */
static int DKTemplePatchCryptidsImpl(void) {
    int fixed = 0;
    uint32_t one = 1;
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name || !strstr(name, "/Aweme.app/")) continue;
        const struct mach_header_64 *h = (const struct mach_header_64 *)_dyld_get_image_header(i);
        if (!h || !DKTempleSafeReadableRange(h, sizeof(*h))) continue;
        if (h->magic != MH_MAGIC_64) continue;
        uintptr_t cur = (uintptr_t)(h + 1);
        if (h->sizeofcmds > 64 * 1024 * 1024 || !DKTempleSafeReadableRange((void *)cur, h->sizeofcmds)) continue;
        uintptr_t end = cur + h->sizeofcmds;
        for (uint32_t j = 0; j < h->ncmds; j++) {
            struct load_command *lc = (struct load_command *)cur;
            if (cur > end || end - cur < sizeof(*lc)) break;
            if (lc->cmdsize < sizeof(*lc) || lc->cmdsize > end - cur) break;
            if (lc->cmd == LC_ENCRYPTION_INFO_64 && lc->cmdsize >= sizeof(struct encryption_info_command_64)) {
                struct encryption_info_command_64 *ei = (void *)lc;
                if (DKTempleSafeReadable(&ei->cryptid) && ei->cryptid == 0 &&
                    DKTempleSafeWrite(&ei->cryptid, &one, sizeof(one))) fixed++;
            } else if (lc->cmd == LC_ENCRYPTION_INFO && lc->cmdsize >= sizeof(struct encryption_info_command)) {
                struct encryption_info_command *ei = (void *)lc;
                if (DKTempleSafeReadable(&ei->cryptid) && ei->cryptid == 0 &&
                    DKTempleSafeWrite(&ei->cryptid, &one, sizeof(one))) fixed++;
            }
            cur += lc->cmdsize;
        }
    }
    if (fixed) DKTempleLog(@"cryptid fixed=%d", fixed);
    return fixed;
}

/* ---------- bundle 身份 ---------- */
// 只恢复宿主包身份，不伪造签名团队、App Store ID 或支付权益。
static NSDictionary *DKTempleIdentityKeys(void) {
    return @{@"CFBundleIdentifier": DKTempleRealBundle(), @"CHANNEL_NAME": @"App Store"};
}

static NSString *(*o_bid)(id, SEL);
static NSString *h_bid(id self, SEL _cmd) { if (self == gDKTempleMain) return DKTempleRealBundle(); return o_bid(self, _cmd); }

static NSDictionary *(*o_info)(id, SEL);
static NSDictionary *h_info(id self, SEL _cmd) {
    NSDictionary *d = o_info(self, _cmd);
    if (self != gDKTempleMain || !d) return d;
    static NSDictionary *cached;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *copy = [d mutableCopy];
        [copy addEntriesFromDictionary:DKTempleIdentityKeys()];
        cached = [copy copy];
    });
    return cached ?: d;
}

static id (*o_key)(id, SEL, NSString *);
static id h_key(id self, SEL _cmd, NSString *k) {
    if (self == gDKTempleMain && [k isKindOfClass:[NSString class]]) {
        id v = DKTempleIdentityKeys()[k];
        if (v) return v;
    }
    return o_key(self, _cmd, k);
}

/* ---------- mobileprovision 屏蔽 ---------- */
static NSString *(*o_pathRes)(id, SEL, NSString *, NSString *);
static NSString *h_pathRes(id self, SEL _cmd, NSString *n, NSString *e) {
    if (self != gDKTempleMain) return o_pathRes(self, _cmd, n, e);
    if ([n isEqualToString:@"embedded"] && [e isEqualToString:@"mobileprovision"]) return nil;
    return o_pathRes(self, _cmd, n, e);
}
static NSString *(*o_pathResDir)(id, SEL, NSString *, NSString *, NSString *);
static NSString *h_pathResDir(id self, SEL _cmd, NSString *n, NSString *e, NSString *d) {
    if (self != gDKTempleMain) return o_pathResDir(self, _cmd, n, e, d);
    if ([n isEqualToString:@"embedded"] && [e isEqualToString:@"mobileprovision"]) return nil;
    return o_pathResDir(self, _cmd, n, e, d);
}
static NSURL *(*o_urlRes)(id, SEL, NSString *, NSString *);
static NSURL *h_urlRes(id self, SEL _cmd, NSString *n, NSString *e) {
    if (self != gDKTempleMain) return o_urlRes(self, _cmd, n, e);
    if ([n isEqualToString:@"embedded"] && [e isEqualToString:@"mobileprovision"]) return nil;
    return o_urlRes(self, _cmd, n, e);
}
static NSURL *(*o_receipt)(id, SEL);
static NSURL *h_receipt(id self, SEL _cmd) {
    NSURL *u = o_receipt(self, _cmd);
    if (self != gDKTempleMain) return u;
    if (u.path && [u.path rangeOfString:@"sandboxReceipt"].location != NSNotFound)
        return [NSURL fileURLWithPath:[u.path stringByReplacingOccurrencesOfString:@"sandboxReceipt" withString:@"receipt"]];
    if (!u) return [NSURL fileURLWithPath:[NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"StoreKit/receipt"]];
    return u;
}

/* ---------- header 改写（header 名结果缓存，重复头名只做一次字典命中） ---------- */
static BOOL isBundleHeader(NSString *f) {
    if (![f isKindOfClass:NSString.class]) return NO;
    NSUInteger n = f.length;
    if (n < 8 || n > 17) return NO;
    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionaryWithCapacity:32]; });
    NSNumber *hit = nil;
    @synchronized (cache) { hit = cache[f]; }
    if (hit) return hit.boolValue;
    BOOL r = NO;
    if ([f rangeOfString:@"undle" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        r = [f caseInsensitiveCompare:@"X-Bundle-ID"] == NSOrderedSame ||
            [f caseInsensitiveCompare:@"X-App-Bundle-ID"] == NSOrderedSame ||
            [f caseInsensitiveCompare:@"bundle_id"] == NSOrderedSame ||
            [f caseInsensitiveCompare:@"bundleId"] == NSOrderedSame ||
            [f caseInsensitiveCompare:@"bundle-identifier"] == NSOrderedSame ||
            [f caseInsensitiveCompare:@"bundle_identifier"] == NSOrderedSame ||
            [f caseInsensitiveCompare:@"app-bundle-id"] == NSOrderedSame;
    }
    @synchronized (cache) {
        if (cache.count > 128) [cache removeAllObjects];
        cache[[f copy]] = @(r);
    }
    return r;
}
static void (*o_setVal)(id, SEL, NSString *, NSString *);
static void h_setVal(id self, SEL _cmd, NSString *v, NSString *f) { if (isBundleHeader(f) && [v isEqualToString:gDKTempleOriginalBundle]) v = DKTempleRealBundle(); o_setVal(self, _cmd, v, f); }
static void (*o_addVal)(id, SEL, NSString *, NSString *);
static void h_addVal(id self, SEL _cmd, NSString *v, NSString *f) { if (isBundleHeader(f) && [v isEqualToString:gDKTempleOriginalBundle]) v = DKTempleRealBundle(); o_addVal(self, _cmd, v, f); }
static void (*o_setHdr)(id, SEL, NSDictionary *);
static void h_setHdr(id self, SEL _cmd, NSDictionary *h) {
    if (!h) { o_setHdr(self, _cmd, h); return; }
    BOOL changed = NO;
    NSMutableDictionary *m = nil;
    for (NSString *k in h) {
        if (isBundleHeader(k) && [h[k] isEqual:gDKTempleOriginalBundle]) {
            if (!m) m = [h mutableCopy];
            m[k] = DKTempleRealBundle();
            changed = YES;
        }
    }
    o_setHdr(self, _cmd, changed ? m : h);
}

/* ---------- 安装：核对签名，继承方法用 class_addMethod，不修改祖先类 ---------- */
static BOOL DKTempleInstall(Class cls, const char *name, IMP replacement, IMP *original, char result, unsigned args) {
    SEL selector = sel_registerName(name);
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != args) return NO;
    char *returnType = method_copyReturnType(method);
    BOOL valid = returnType && returnType[0] == result;
    free(returnType);
    for (unsigned i = 2; valid && i < args; i++) {
        char *type = method_copyArgumentType(method, i);
        valid = type && type[0] == '@';
        free(type);
    }
    if (!valid) return NO;
    *original = method_getImplementation(method);
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) method_setImplementation(method, replacement);
    gDKTempleHookCount++;
    return YES;
}

void DKTempleSessionStart(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gDKTempleMain = [NSBundle mainBundle];
        gDKTempleOriginalBundle = [gDKTempleMain.bundleIdentifier copy];
        Class nb = objc_getClass("NSBundle");
        if (nb) {
            DKTempleInstall(nb, "bundleIdentifier", (IMP)h_bid, (IMP *)&o_bid, '@', 2);
            DKTempleInstall(nb, "infoDictionary", (IMP)h_info, (IMP *)&o_info, '@', 2);
            DKTempleInstall(nb, "objectForInfoDictionaryKey:", (IMP)h_key, (IMP *)&o_key, '@', 3);
            DKTempleInstall(nb, "pathForResource:ofType:", (IMP)h_pathRes, (IMP *)&o_pathRes, '@', 4);
            DKTempleInstall(nb, "pathForResource:ofType:inDirectory:", (IMP)h_pathResDir, (IMP *)&o_pathResDir, '@', 5);
            DKTempleInstall(nb, "URLForResource:withExtension:", (IMP)h_urlRes, (IMP *)&o_urlRes, '@', 4);
            DKTempleInstall(nb, "appStoreReceiptURL", (IMP)h_receipt, (IMP *)&o_receipt, '@', 2);
        }

        Class mr = objc_getClass("NSMutableURLRequest");
        if (mr) {
            DKTempleInstall(mr, "setValue:forHTTPHeaderField:", (IMP)h_setVal, (IMP *)&o_setVal, 'v', 4);
            DKTempleInstall(mr, "addValue:forHTTPHeaderField:", (IMP)h_addVal, (IMP *)&o_addVal, 'v', 4);
        }
        Class sq = objc_getClass("NSURLSessionConfiguration");
        if (sq) {
            DKTempleInstall(sq, "setHTTPAdditionalHeaders:", (IMP)h_setHdr, (IMP *)&o_setHdr, 'v', 3);
        }

    });
}

void DKTemplePatchCryptids(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gDKTemplePatchedCryptids = DKTemplePatchCryptidsImpl(); });
}

NSString *DKTempleRuntimeSummary(void) {
    return [NSString stringWithFormat:@"身份 hook：%lu/10；cryptid 改写：%d。仅报告本进程执行结果，不代表登录、下单或付款已验证。",
        (unsigned long)gDKTempleHookCount, gDKTemplePatchedCryptids];
}
