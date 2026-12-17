// DTempleSu integration, MIT. See legal/DTempleSu-MIT.txt.
// Settings use DYKiller's existing lifecycle hook; this module installs no UI hooks.
#import "DKTempleLoginPay.h"
#import "DKTempleStatusProbe.h"
#import "DKTempleEasterEgg.h"
#import "DKSettings.h"
#import "DKKeys.h"
#import <objc/runtime.h>

extern NSString *DKTempleEnvStatusText(void);
static BOOL gTempleIdentity, gTempleCryptid, gTempleEnvironment;

static BOOL DKTempleSupportedHost(void) {
    return [NSBundle.mainBundle.bundleIdentifier hasPrefix:@"com.ss.iphone.ugc.Aweme"];
}

static void DKTempleAlert(UIViewController *presenter, NSString *title, NSString *message) {
    if (!presenter || presenter.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleCancel handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void DKTempleWaitForHost(NSUInteger attempt) {
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (!window.isKeyWindow || !window.rootViewController) continue;
        // Snapshot only at process start. Changing preferences never performs memory writes live.
        if (gTempleIdentity) DKTempleSessionStart();
        if (gTempleCryptid) DKTemplePatchCryptids();
        if (gTempleEnvironment) DKTempleEnvPrepare();
        return;
    }
    if (attempt >= 240) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{
        DKTempleWaitForHost(attempt + 1);
    });
}

static AWESettingItemModel *DKTempleCapabilityItem(NSString *key, NSString *title, BOOL account) {
    return DKSettingsWithoutBackup(DKMakeAction(key, title, nil, ^(AWESettingItemModel *item, UIViewController *presenter) {
        NSString *uid = DKTempleCheckAccountIdentifier();
        NSString *capability = account ? nil : ([key isEqual:DKKeyTempleGroupon] ? DKTempleCheckGrouponClass() : DKTempleCheckPayClass());
        NSString *message = account
            ? (uid.length ? [NSString stringWithFormat:@"当前账号 UID：%@\n只读取宿主登录态，不修改账号或服务端权益。", uid]
                          : @"当前未读到登录账号。可能尚未登录，或此抖音版本的用户服务不匹配；不能据此认定登录失效。")
            : [NSString stringWithFormat:@"账号：%@\n能力类：%@\n\n发现类仅说明客户端包含相关代码，不代表团购可下单、收银台可拉起或付款成功。实际业务尚未验证。",
                uid.length ? @"已读到登录态" : @"未读到登录态", capability ?: @"未发现（可能尚未加载）"];
        DKTempleAlert(presenter, title, message);
    }));
}

static AWESettingItemModel *DKTempleCompatibilitySwitch(NSString *key, NSString *title, NSString *detail) {
    // Device-dependent experimental switches must not become enabled through a settings import.
    AWESettingItemModel *item = DKMakeSwitch(key, title, detail);
    return DKSettingsWithoutBackup(DKSettingsNeedsRestart(item));
}

__attribute__((constructor))
static void DKTempleInit(void) {
    @autoreleasepool {
        DKSettingsRegister(DKKeyTempleAccount, ^{ return DKTempleCapabilityItem(DKKeyTempleAccount, @"账号登录状态", YES); });
        DKSettingsRegister(DKKeyTempleGroupon, ^{ return DKTempleCapabilityItem(DKKeyTempleGroupon, @"团购能力检测", NO); });
        DKSettingsRegister(DKKeyTemplePay, ^{ return DKTempleCapabilityItem(DKKeyTemplePay, @"支付能力检测", NO); });
        DKSettingsRegister(DKKeyTempleIdentity, ^{
            return DKTempleCompatibilitySwitch(DKKeyTempleIdentity, @"自签身份兼容（重启生效）",
                @"源自 DTempleSu；默认关闭。恢复主包标识与渠道、隐藏 embedded.mobileprovision 查询、兼容收据路径及包标识请求头。抖音 41.3.0 未验证；不会创建有效收据或解锁付费权益。");
        });
        DKSettingsRegister(DKKeyTempleCryptid, ^{
            return DKTempleCompatibilitySwitch(DKKeyTempleCryptid, @"cryptid 兼容（实验，需重启）",
                @"默认关闭。主界面出现后尝试改写内存中的加密标记；不改磁盘文件。可执行页或不可写页会跳过。上游曾有启动死锁记录，当前设备未验证。");
        });
        DKSettingsRegister(DKKeyTempleEnvironment, ^{
            return DKTempleCompatibilitySwitch(DKKeyTempleEnvironment, @"团购环境兼容（实验，需重启）",
                @"默认关闭。源自 DTempleSu 的团购通行：主界面出现后改写 dyld 镜像路径，不删除镜像、不改数组数量。iOS 15.1.1 / 26.7.3 与抖音 41.3.0 均未验证；不代表可以下单或支付。");
        });
        DKSettingsRegister(DKKeyTempleDiagnostics, ^{
            return DKSettingsWithoutBackup(DKMakeAction(DKKeyTempleDiagnostics, @"运行机制核对", nil, ^(AWESettingItemModel *item, UIViewController *presenter) {
                NSMutableString *text = [NSMutableString stringWithFormat:@"抖音 %@ · iOS %@\n%@\n%@\n本次启动开关：身份 %@ / cryptid %@ / 环境 %@\n",
                    [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"], UIDevice.currentDevice.systemVersion,
                    DKTempleRuntimeSummary(), DKTempleEnvStatusText(), gTempleIdentity ? @"开" : @"关", gTempleCryptid ? @"开" : @"关", gTempleEnvironment ? @"开" : @"关"];
                for (NSString *name in @[@"AWESettingBaseViewController", @"AWESettingsViewModel", @"AWESettingSectionModel", @"AWESettingItemModel", @"AWEUserService", @"DYUserServiceImp", @"AWEAccountManager", @"IESLiveUserServiceImpl"]) {
                    Class cls = NSClassFromString(name);
                    [text appendFormat:@"\n%@: %@", name, cls ? @"存在" : @"未发现"];
                    if ([name isEqual:@"AWESettingBaseViewController"] && cls) {
                        Method method = class_getInstanceMethod(cls, @selector(viewWillAppear:));
                        [text appendFormat:@" · viewWillAppear: %s", method ? method_getTypeEncoding(method) : "missing"];
                    }
                }
                DKTempleAlert(presenter, @"DTempleSu 运行核对", text);
            }));
        });
        DKSettingsRegister(DKKeyTempleAbout, ^{
            return DKSettingsWithoutBackup(DKMakeAction(DKKeyTempleAbout, @"DTempleSu 彩蛋", @"TempleLab · MIT · d550fe26。连点礼盒 20 次播放动画；减少动态效果开启时跳过。", ^(AWESettingItemModel *item, UIViewController *presenter) {
                DKTempleShowEasterEggPanel();
            }));
        });
        // Do not migrate dai_pass_groupon_enabled automatically: the old opt-in was for another dylib.
        if (!DKTempleSupportedHost()) return;
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        gTempleIdentity = [defaults boolForKey:DKKeyTempleIdentity];
        gTempleCryptid = [defaults boolForKey:DKKeyTempleCryptid];
        gTempleEnvironment = [defaults boolForKey:DKKeyTempleEnvironment];
        if (!gTempleIdentity && !gTempleCryptid && !gTempleEnvironment) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ DKTempleWaitForHost(0); });
    }
}
