//
// DKTabBarCustomIcons.xm
// DYKiller
//
// 底栏五个按钮的自定义图片：设置页选图 → 圆形裁剪 → 按抖音 tabID 存成 PNG。
// 与拍摄图标（DKPlusIcon.xm）同一路做法：文件是唯一的状态来源，不另存一个 bool 偏好；
// 悬浮玻璃底栏与抖音原生底栏都生效（见 DKGlassTabBar.xm、DKTabBarAppearance.xm）。
// 全程不改抖音自己的按钮图标，原生底栏默认样式下只换 inner 里图标视图的图片，
// 清除时按备份恢复原图。
//

#import "DKTabBarCustomIcons.h"
#import "DKIconCropper.h"
#import "DKTabBarAppearance.h"
#import "DouyinHeaders.h"
#import "DKKeys.h"
#import "DKSettings.h"

#import <PhotosUI/PhotosUI.h>
#import <objc/runtime.h>

static char kDKTabIconPickerRelayKey;

// 备份恢复时接受的图标：与 DKIconCropper 的输出一致，正方形 PNG，边长 128–512。
static const NSUInteger kDKTabIconMinSide = 128;
static const NSUInteger kDKTabIconMaxSide = 512;
static const NSUInteger kDKTabIconMaxBytes = 4 * 1024 * 1024;

// 弹窗里缩略图/占位文案的高度。
static const CGFloat kDKTabIconPreviewSide = 88.0;
static const CGFloat kDKTabIconPreviewPadding = 8.0;
static const CGFloat kDKTabIconPreviewWidth = 250.0;

#pragma mark - 存储

// 文件是这个功能唯一的状态来源，不另存一个 bool 偏好——两份状态迟早会打架。
static NSString *DKTabIconDirectory(void) {
static NSString *directory = nil;
static dispatch_once_t once;
dispatch_once(&once, ^{
NSString *support = [NSSearchPathForDirectoriesInDomains(
NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
directory = [support stringByAppendingPathComponent:@"DYKiller"];
[NSFileManager.defaultManager createDirectoryAtPath:directory
withIntermediateDirectories:YES
attributes:nil
error:NULL];
});
return directory;
}

static NSString *DKTabIconPath(NSString *tabID) {
if (!tabID) return nil;
return [DKTabIconDirectory() stringByAppendingPathComponent:
[NSString stringWithFormat:@"tab-icon-%@.png", tabID]];
}

// 未读盘的 tab 不在表里；读过但无文件的记 NSNull，免得每次都命中磁盘。
static NSMutableDictionary *DKTabIconCache(void) {
static NSMutableDictionary *cache = nil;
static dispatch_once_t once;
dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary];});
return cache;
}

UIImage *DKTabBarCustomIcon(NSString *tabID) {
if (!tabID) return nil;
NSMutableDictionary *cache = DKTabIconCache();
id cached = cache[tabID];
if (cached == NSNull.null) return nil;
if ([cached isKindOfClass:UIImage.class]) return cached;
UIImage *image = [UIImage imageWithContentsOfFile:DKTabIconPath(tabID)];
cache[tabID] = image?: (id)NSNull.null;
return image;
}

static NSCache<NSString *, UIImage *> *DKTabIconScaledCache(void) {
static NSCache *cache = nil;
static dispatch_once_t once;
dispatch_once(&once, ^{ cache = [[NSCache alloc] init];});
return cache;
}

UIImage *DKTabBarCustomIconScaled(NSString *tabID, CGFloat side) {
UIImage *source = DKTabBarCustomIcon(tabID);
if (!source || side <= 0) return nil;
NSString *key = [NSString stringWithFormat:@"%@|%.2f", tabID, side];
UIImage *cached = [DKTabIconScaledCache() objectForKey:key];
if (cached) return cached;
UIGraphicsImageRendererFormat *format = UIGraphicsImageRendererFormat.preferredFormat;
format.opaque = NO;
UIImage *image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:format]
imageWithActions:^(UIGraphicsImageRendererContext *context) {
[source drawInRect:CGRectMake(0, 0, side, side)];
}];
image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
if (image) [DKTabIconScaledCache() setObject:image forKey:key];
return image;
}

// 写盘失败时内存也不改：界面显示的与磁盘上的必须是同一件事。
static void DKTabIconStore(NSString *tabID, UIImage *icon) {
if (!tabID) return;
NSString *path = DKTabIconPath(tabID);
if (!icon) {
[NSFileManager.defaultManager removeItemAtPath:path error:NULL];
DKTabIconCache()[tabID] = NSNull.null;
return;
}
NSData *data = UIImagePNGRepresentation(icon);
if (!data || ![data writeToFile:path atomically:YES]) return;
DKTabIconCache()[tabID] = icon;
[DKTabIconScaledCache() removeAllObjects];
}

// 文件被备份恢复替换或删除后，丢掉内存里的旧图，下次取图重新读盘。
void DKTabBarCustomIconReload(void) {
[DKTabIconCache() removeAllObjects];
[DKTabIconScaledCache() removeAllObjects];
DKTabBarAppearanceRefresh();
}

NSString *DKTabBarCustomIconDetail(NSString *tabID) {
return DKTabBarCustomIcon(tabID)? @"已自定义": @"抖音默认";
}

// detail 一律按落地后的真实状态重取，不按「打算设成什么」写。
static void DKTabIconDidChange(NSString *tabID, AWESettingItemModel *item) {
DKTabBarAppearanceRefresh();
if (item) item.detail = DKTabBarCustomIconDetail(tabID);
DKSettingsReloadCurrentPage();
}

#pragma mark - 裁剪

static void DKTabIconPresentCropper(UIViewController *presenter, UIImage *image,
void (^completion)(UIImage *cropped)) {
if (!presenter ||!image) {
if (completion) completion(nil);
return;
}
DKIconCropper *cropper = [[DKIconCropper alloc] initWithImage:image completion:completion];
if (cropper) [presenter presentViewController:cropper animated:YES completion:nil];
else if (completion) completion(nil);
}

#pragma mark - 相册

@interface DKTabIconPickerRelay: NSObject <PHPickerViewControllerDelegate>
@property (nonatomic, weak) UIViewController *presenter;
@property (nonatomic, copy) void (^completion)(UIImage *cropped);
@end

@implementation DKTabIconPickerRelay

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
NSItemProvider *provider = results.firstObject.itemProvider;
// 只捕获目标对象，不捕获 self：relay 挂在 picker 上，picker 一消失它就走了，
// 而取图是异步的，回来时 self 早已为 nil。
__weak UIViewController *presenter = self.presenter;
void (^completion)(UIImage *) = self.completion;

// 裁剪页要等相册收完再开：present 不能压在别人的 dismiss 动画上。
[picker dismissViewControllerAnimated:YES completion:^{
if (![provider canLoadObjectOfClass:UIImage.class]) {
if (completion) completion(nil);
return;
}
[provider loadObjectOfClass:UIImage.class
completionHandler:^(UIImage *image, __unused NSError *error) {
dispatch_async(dispatch_get_main_queue(), ^{
if (![image isKindOfClass:UIImage.class]) {
if (completion) completion(nil);
return;
}
DKTabIconPresentCropper(presenter, image, completion);
});
}];
}];
}

@end

// 不建 PHPhotoLibrary，走进程外选取：不申请相册权限，也就不弹权限请求。
static void DKTabIconPick(UIViewController *presenter, void (^completion)(UIImage *cropped)) {
if (!presenter) {
if (completion) completion(nil);
return;
}

PHPickerConfiguration *configuration = [[PHPickerConfiguration alloc] init];
configuration.filter = PHPickerFilter.imagesFilter;
configuration.selectionLimit = 1;

PHPickerViewController *picker =
[[PHPickerViewController alloc] initWithConfiguration:configuration];
DKTabIconPickerRelay *relay = [[DKTabIconPickerRelay alloc] init];
relay.presenter = presenter;
relay.completion = completion;
picker.delegate = relay;
// delegate 是弱引用，relay 得跟着 picker 一起活着。
objc_setAssociatedObject(picker, &kDKTabIconPickerRelayKey, relay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
[presenter presentViewController:picker animated:YES completion:nil];
}

#pragma mark - 弹窗

// 居中必须用约束，不能用 frame + autoresizing：box.view 建出来时是整屏宽，
// 之后被 alert 压到自己的内容宽度，autoresizing 按的左右余量等比分配，
// 于是内容会偏向余量小的一侧——实测缩略图明显偏左。
static UIViewController *DKTabIconPreviewBox(UIImage *icon) {
UIViewController *box = [[UIViewController alloc] init];
box.preferredContentSize = CGSizeMake(kDKTabIconPreviewWidth, kDKTabIconPreviewSide + kDKTabIconPreviewPadding * 2.0);

UIView *content = nil;
if (icon) {
UIImageView *thumbnail = [[UIImageView alloc] initWithImage:icon];
thumbnail.contentMode = UIViewContentModeScaleAspectFit;
content = thumbnail;
} else {
UILabel *label = [[UILabel alloc] init];
label.text = @"选择图标";
label.textAlignment = NSTextAlignmentCenter;
label.font = [UIFont systemFontOfSize:15.0];
label.textColor = UIColor.secondaryLabelColor;
content = label;
}

content.translatesAutoresizingMaskIntoConstraints = NO;
[box.view addSubview:content];
[NSLayoutConstraint activateConstraints:@[
[content.centerXAnchor constraintEqualToAnchor:box.view.centerXAnchor],
[content.topAnchor constraintEqualToAnchor:box.view.topAnchor constant:kDKTabIconPreviewPadding],
[content.widthAnchor constraintEqualToConstant:kDKTabIconPreviewSide],
[content.heightAnchor constraintEqualToConstant:kDKTabIconPreviewSide]
]];
return box;
}

static void DKTabIconShowDialog(NSString *tabID, NSString *name,
AWESettingItemModel *item, UIViewController *presenter) {
UIImage *icon = DKTabBarCustomIcon(tabID);
UIAlertController *alert =
[UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"更换%@图标", name]
message:nil
preferredStyle:UIAlertControllerStyleAlert];
[alert setValue:DKTabIconPreviewBox(icon) forKey:@"contentViewController"];

__weak AWESettingItemModel *weakItem = item;
__weak UIViewController *weakPresenter = presenter;

UIAlertAction *clear = [UIAlertAction actionWithTitle:@"清除"
style:UIAlertActionStyleDestructive
handler:^(__unused UIAlertAction *action) {
DKTabIconStore(tabID, nil);
DKTabIconDidChange(tabID, weakItem);
}];
clear.enabled = icon!= nil;
[alert addAction:clear];

[alert addAction:[UIAlertAction actionWithTitle:@"选择"
style:UIAlertActionStyleDefault
handler:^(__unused UIAlertAction *action) {
// 退一拍再开相册：直接 present 会压在 alert 自己的消失动画上。
dispatch_async(dispatch_get_main_queue(), ^{
DKTabIconPick(weakPresenter, ^(UIImage *cropped) {
if (!cropped) return;
DKTabIconStore(tabID, cropped);
DKTabIconDidChange(tabID, weakItem);
});
});
}]];

// Alert 点外部不消失，没有这一项就没有退出路径。
[alert addAction:[UIAlertAction actionWithTitle:@"取消"
style:UIAlertActionStyleCancel
handler:nil]];
[presenter presentViewController:alert animated:YES completion:nil];
}

#pragma mark - 设置项注册

static void DKRegisterTabIcon(NSString *key, NSString *tabID, NSString *name) {
DKSettingsRegister(key, ^AWESettingItemModel *{
AWESettingItemModel *item = DKMakeAction(key, [NSString stringWithFormat:@"%@图标", name],
DKTabBarCustomIconDetail(tabID),
^(AWESettingItemModel *it, UIViewController *presenter) {
DKTabIconShowDialog(tabID, name, it, presenter);
});
DKSettingsValue *icon = [DKSettingsValue imageWithName:key path:DKTabIconPath(tabID) types:@[ @"public.png"]
maxBytes:kDKTabIconMaxBytes minSide:kDKTabIconMinSide
maxSide:kDKTabIconMaxSide square:YES];
DKSettingsWithValues(item, @[ icon], ^NSString *(NSArray *values, __unused BOOL brief) {
return values[0] == NSNull.null? @"抖音默认": @"已自定义";
});
DKSettingsOnChange(item, ^{ DKTabBarCustomIconReload();});
return DKSettingsWithInfo(item, [NSString stringWithFormat:
@"从相册选一张图片裁成圆形，作为「%@」按钮的图标；有图片即生效，清除后恢复抖音默认。悬浮玻璃底栏与抖音原生底栏都生效。", name]);
});
}

%ctor {
DKRegisterTabIcon(DKKeyTabIconHome, @"homepage_home", @"首页");
DKRegisterTabIcon(DKKeyTabIconFriends, @"homepage_familiar", @"朋友");
DKRegisterTabIcon(DKKeyTabIconMall, @"homepage_mall", @"商城");
DKRegisterTabIcon(DKKeyTabIconNotification, @"homepage_notification", @"消息");
DKRegisterTabIcon(DKKeyTabIconProfile, @"homepage_profile", @"我");
}
