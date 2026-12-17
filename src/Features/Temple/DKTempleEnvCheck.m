// Adapted from TempleLab/DTempleSu d550fe26 (MIT). Copyright (c) 2026 TempleLab.
// Full license: legal/DTempleSu-MIT.txt. Integration changes: doimty, 2026-12-17.
// DKTempleEnvCheck.m
// 可选团购环境兼容：主界面出现后执行一次。修改 dyld 路径依然存在未验证风险。

#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import <mach-o/dyld_images.h>
#import <mach-o/loader.h>
#import <mach/mach.h>
#import <mach/task.h>
#import <mach/task_info.h>
#import <string.h>
#import <dlfcn.h>
#import "DKTempleSafeMem.h"


static const struct mach_header *g_self = NULL;
static int g_index = -1;
static int g_count = 0;

static const char *const kTempleAllowedNames[] = {
    "Aweme",
    "AAAWELoadManager",
    "AWEExtensionsFramework",
    "AWESearchFramework",
    "AWEVideoWidget",
    "AwemeBroadcastExtension",
    "AwemeCore",
    "AwemeDYShareExtension",
    "AwemeNotificationService",
    "AwemeSiriExtension",
    "AwemeVideoNotification",
    "AwemeWidgetExtension",
    "AwemeWidgetIntentsExtension",
    "ByteRtsEngineKit",
    "EffectSDKFramework",
    "OmniStream",
    "RTCLive",
    "RTCLiveNICOExtension",
    "RTCLiveScreenCapturer",
    "StreamCore",
    "TTFFmpeg",
    "TXStartSDK",
    "boringssl",
    "byteaudio",
    "bytevc0",
    "bytevc1enc",
    "isecgm",
    "libvcn",
    "nativeserver",
};

static BOOL allowed(const char *p) {
    if (!p || !p[0]) return YES;
    if (p[0] == '/' && (p[1]=='S' || p[1]=='u' || p[1]=='L')) {
        if (!strncmp(p, "/System/", 8) || !strncmp(p, "/usr/lib/", 9) || !strncmp(p, "/Library/", 9))
            return YES;
    }
    // 宿主 .app/Frameworks 下的官方 framework 一律放行（41.6 新增 AudioXAAC 等，旧白名单会误删）
    if (strstr(p, ".app/Frameworks/") && strstr(p, ".framework/")) return YES;
    const char *b = strrchr(p, '/');
    b = b ? b + 1 : p;
    for (size_t i = 0; i < sizeof(kTempleAllowedNames) / sizeof(*kTempleAllowedNames); i++) {
        if (!strcmp(b, kTempleAllowedNames[i])) return YES;
    }
    return NO;
}

static struct dyld_all_image_infos *infos(void) {
    typedef kern_return_t (*TI)(mach_port_t, task_flavor_t, task_info_t, mach_msg_type_number_t *);
    static TI f = NULL;
    static BOOL tried = NO;
    if (!tried) { tried = YES; f = (TI)dlsym(RTLD_DEFAULT, "task_info"); }

    struct dyld_all_image_infos *r = NULL;
    if (f) {
        struct task_dyld_info ti;
        mach_msg_type_number_t c = TASK_DYLD_INFO_COUNT;
        if (f(mach_task_self(), TASK_DYLD_INFO, (task_info_t)&ti, &c) == KERN_SUCCESS)
            r = (struct dyld_all_image_infos *)(uintptr_t)ti.all_image_info_addr;
    }

    return r;
}

// 不再 memmove 删除条目 / 改 infoArrayCount：数组长度和顺序保持原样，只把 imageFilePath 指针
// 换成系统库路径。读/写前都走 vm_region_64 校验，写完还原页面 protection。
int DKTempleEnvRefresh(void) {
    struct dyld_all_image_infos *inf = infos();
    if (!inf || !DKTempleSafeReadableRange(inf, sizeof(*inf))) return 0;
    uint32_t n = inf->infoArrayCount;
    struct dyld_image_info *arr = (struct dyld_image_info *)inf->infoArray;
    if (!arr || n == 0 || n > 16384 || !DKTempleSafeReadableRange(arr, (size_t)n * sizeof(*arr))) return 0;
    static const char *fake = "/usr/lib/libSystem.B.dylib";
    int c = 0;
    for (uint32_t i = 0; i < n; i++) {
        struct dyld_image_info *e = &arr[i];
        if (!DKTempleSafeReadableRange(e, sizeof(*e))) break;
        const char *p = e->imageFilePath;
        BOOL hit = (g_self && e->imageLoadAddress == g_self);
        if (!hit && p) {
            // 限长、逐字节检查；不能让 strstr/strlen 跨出可读区间。
            size_t length = 0;
            while (length < 4096 && DKTempleSafeReadable(p + length) && p[length]) length++;
            if (length < 4096 && DKTempleSafeReadable(p + length)) hit = !allowed(p);
        }
        if (!hit) continue;
        if (DKTempleSafeWrite(&e->imageFilePath, &fake, sizeof(fake))) {
            if (c == 0) g_index = (int)i;
            c++;
        }
    }
    g_count += c;
    return c;
}

NSString *DKTempleEnvStatusText(void) {
    return [NSString stringWithFormat:@"本进程已改写镜像路径 %d 项；下单/支付结果未验证", g_count];
}

void DKTempleEnvPrepare(void) {
    Dl_info di;
    typedef int (*DL)(const void *, Dl_info *);
    static DL f = NULL;
    static BOOL tried = NO;
    if (!tried) { tried = YES; f = (DL)dlsym(RTLD_DEFAULT, "dladdr"); }
    if (!f || !f((const void *)&DKTempleEnvPrepare, &di) || !di.dli_fbase) {
        return;
    }
    g_self = (const struct mach_header *)di.dli_fbase;
    int c = DKTempleEnvRefresh();
    (void)c;
}
