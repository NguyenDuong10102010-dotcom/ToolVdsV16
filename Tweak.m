// ngduong v15 - Video Star tool
// Thay Media (bảng của app) · Nhập QR Hàng Loạt + tự thay ảnh + tự bấm Tạo · Lịch sử code + ảnh QR · Dò ảnh QR
// Credits: Ng Hoang Minh Duong, Painuzz
#import <mach-o/dyld.h>
#import <os/proc.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <sys/mman.h>
#import <sys/time.h>
#import <pthread.h>
#import <unistd.h>
#import <execinfo.h>
#import <signal.h>
#import <fcntl.h>
#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreMotion/CoreMotion.h>
#import <PhotosUI/PhotosUI.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <CoreMedia/CoreMedia.h>
#import <Security/Security.h>
#import <mach/mach.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>
#import <ifaddrs.h>
#import <arpa/inet.h>
#import <net/if.h>


#pragma mark - Tương thích iOS 13+ (UIAction chỉ có từ iOS 14)
@interface NDBlk : NSObject { @public void (^h)(void); } - (void)fire:(id)s; @end
@implementation NDBlk - (void)fire:(id)s { if (h) h(); } @end
static void NDAdd(UIControl *c, void (^h)(UIAction *a)) {
    // kiểm tra bằng runtime (không dùng @available vì cần thư viện compiler-rt, build Theos bị lỗi ___isOSVersionAtLeast)
    Class ua = NSClassFromString(@"UIAction");
    if (ua && [c respondsToSelector:NSSelectorFromString(@"addAction:forControlEvents:")]) { [c addAction:[ua actionWithHandler:h] forControlEvents:UIControlEventTouchUpInside]; return; }
    NDBlk *k = [NDBlk new]; k->h = ^{ h(nil); };
    objc_setAssociatedObject(c, "ndblk", k, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [c addTarget:k action:@selector(fire:) forControlEvents:UIControlEventTouchUpInside];
}

static NSMutableString *gLog;
static UIButton *gFpsBtn; static int gWantFPS;
static NSUInteger gTotalReplaced = 0;

static NSString *NDDocFile(NSString *n) {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [doc stringByAppendingPathComponent:n];
}
static NSFileHandle *gLiveFH;
static void Log(NSString *s) {
    if (!gLog) gLog = [NSMutableString new];
    [gLog appendFormat:@"%@\n", s];
    @try {   // ghi ra file ngay (để nếu app văng vẫn còn nhật ký của lần chạy đó)
        if (!gLiveFH) { NSString *pth = NDDocFile(@"ngduong_live.txt"); if (![NSFileManager.defaultManager fileExistsAtPath:pth]) [NSFileManager.defaultManager createFileAtPath:pth contents:nil attributes:nil]; gLiveFH = [NSFileHandle fileHandleForWritingAtPath:pth]; [gLiveFH seekToEndOfFile]; }
        if (gLiveFH.offsetInFile < 300000) [gLiveFH writeData:[[s stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
    } @catch (NSException *e) {}
    if (gLog.length > 6000) [gLog deleteCharactersInRange:NSMakeRange(0, gLog.length - 4000)];
}
static NSString *LogPath(void) {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [doc stringByAppendingPathComponent:@"ngduong_classes.txt"];
}

#pragma mark - Runtime helpers
static long long NumCall(id o, SEL s, BOOL *ok) {
    if (ok) *ok = YES;
    Method m = o ? class_getInstanceMethod(object_getClass(o), s) : NULL;
    if (!m) { if (ok) *ok = NO; return 0; }
    char t[16]; method_getReturnType(m, t, 16);
    switch (t[0]) {
        case 'Q': case 'q': case 'L': case 'l': return ((long long (*)(id, SEL))objc_msgSend)(o, s);
        case 'I': return (long long)((unsigned int (*)(id, SEL))objc_msgSend)(o, s);
        case 'i': return ((int (*)(id, SEL))objc_msgSend)(o, s);
        case 'S': return ((unsigned short (*)(id, SEL))objc_msgSend)(o, s);
        case 's': return ((short (*)(id, SEL))objc_msgSend)(o, s);
        case 'C': return ((unsigned char (*)(id, SEL))objc_msgSend)(o, s);
        case 'c': return ((signed char (*)(id, SEL))objc_msgSend)(o, s);
        case 'B': return ((BOOL (*)(id, SEL))objc_msgSend)(o, s);
    }
    if (ok) *ok = NO; return 0;
}
static long long Num(id o, NSString *sel) { return NumCall(o, NSSelectorFromString(sel), NULL); }
static BOOL Bool(id o, NSString *sel) { return Num(o, sel) != 0; }
static id Obj(id o, NSString *sel) {
    SEL s = NSSelectorFromString(sel);
    if (!o || ![o respondsToSelector:s]) return nil;
    Method m = class_getInstanceMethod(object_getClass(o), s);
    char t[16]; method_getReturnType(m, t, 16);
    if (t[0] != '@') return nil;
    return ((id (*)(id, SEL))objc_msgSend)(o, s);
}
static UIWindow *KeyWindow(void) {
    UIApplication *app = UIApplication.sharedApplication; if (!app) return nil;
    Class wsc = NSClassFromString(@"UIWindowScene");
    if (wsc && [app respondsToSelector:NSSelectorFromString(@"connectedScenes")]) {
        UIWindow *fallback = nil;
        for (id sc in [app valueForKey:@"connectedScenes"]) {
            if (![sc isKindOfClass:wsc]) continue;
            for (UIWindow *x in [sc valueForKey:@"windows"]) { if (x.isKeyWindow) return x; if (!fallback && !x.hidden) fallback = x; }
        }
        if (fallback) return fallback;
    }
    UIWindow *w = app.keyWindow; if (w) return w;
    for (UIWindow *x in app.windows) if (!x.hidden) return x;
    return app.windows.firstObject;
}
static UIViewController *FindVC(Class cls, UIViewController *vc, int d) {
    if (!vc || !cls || d > 14) return nil;
    if ([vc isKindOfClass:cls]) return vc;
    UIViewController *r = FindVC(cls, vc.presentedViewController, d + 1);
    if (r) return r;
    for (UIViewController *c in vc.childViewControllers) { r = FindVC(cls, c, d + 1); if (r) return r; }
    return nil;
}
static UIViewController *TopVC(void) {
    UIViewController *t = KeyWindow().rootViewController;
    while (t.presentedViewController) t = t.presentedViewController;
    return t;
}

#pragma mark - QR hooks + bulk plumbing
static BOOL gChain = NO; static BOOL gBulk = NO, gBulkCancel = NO, gBulkDone = NO;
static __weak id gBulkWiz, gMgr;
static id gPickedQR, gValidQR;
static NSString *const kFit = @"Trùng khớp";
static BOOL gArm = NO, gFilling = NO, gSetupHooked = NO, gCapturing = NO;
typedef id (*SetupFn)(id, SEL, id, unsigned long long, long long, BOOL);
static IMP o_setup;
typedef id (*VidFn)(id, SEL, id, unsigned long long, float, BOOL);
static IMP o_vid; static id gVidAsset; static float gVidVol; static BOOL gVidMulti;
static id h_vid(id self, SEL _cmd, id asset, unsigned long long num, float vol, BOOL multi);
typedef void (^FillDone)(NSDictionary *);
static double SceneGap(void) { NSUserDefaults *u = [NSUserDefaults standardUserDefaults]; return [u objectForKey:@"nd.scenedelay"] ? [u doubleForKey:@"nd.scenedelay"] : 0; }
static BOOL gSceneWaited;
static double StepGap(void) { NSUserDefaults *u = [NSUserDefaults standardUserDefaults]; return [u objectForKey:@"nd.delay"] ? [u doubleForKey:@"nd.delay"] : 0.05; }
static void FillLayersAsync(id engine, id image, unsigned long long srcNum, long long srcType, BOOL clear, double gap, FillDone fin);
static void FillVideoAsync(id engine, id asset, unsigned long long srcNum, float vol, BOOL multi, double gap, FillDone fin);
static void ArmDone(NSDictionary *r);

#pragma mark history
static NSMutableArray *gHist;
static NSData *gLastImg; static NSString *gLastImgCode;
static BOOL gExporting; static NSString *gExpCode; static id gExpImg;
static IMP o_shareCode, o_shareImg, o_savePlist;
static NSArray *gPendImgs, *gPendCodes;
static NSDictionary *gPinMap; static NSSet *gPinSkip; static BOOL gPause3D;
static NSMutableDictionary *gPinLast;
static NSString *HistPath(void) {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [doc stringByAppendingPathComponent:@"ngduong_codes.json"];
}
static void HistLoad(void) {
    if (gHist) return;
    gHist = [NSMutableArray array];
    NSData *d = [NSData dataWithContentsOfFile:HistPath()];
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if ([j isKindOfClass:[NSArray class]]) for (id e in j) if ([e isKindOfClass:[NSDictionary class]]) [gHist addObject:[e mutableCopy]];
}
static void HistSave(void) {
    NSData *d = gHist ? [NSJSONSerialization dataWithJSONObject:gHist options:0 error:nil] : nil;
    if (d) [d writeToFile:HistPath() atomically:YES];
}
static NSMutableDictionary *HistFind(NSString *code) {
    HistLoad();
    for (NSMutableDictionary *e in gHist) if ([e[@"code"] isEqualToString:code]) return e;
    return nil;
}
static NSString *ImgDir(void) {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *d = [doc stringByAppendingPathComponent:@"ngduong_qr"];
    [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}
static NSString *ImgBase(NSString *code) {
    unsigned long long h = 1469598103934665603ULL;
    for (const unsigned char *p = (const unsigned char *)code.UTF8String; p && *p; p++) { h ^= *p; h *= 1099511628211ULL; }
    return [NSString stringWithFormat:@"%016llx", h];
}
static NSString *ImgPath(NSString *code) { return [[ImgDir() stringByAppendingPathComponent:ImgBase(code)] stringByAppendingString:@".jpg"]; }
static NSString *ThumbPath(NSString *code) { return [[ImgDir() stringByAppendingPathComponent:ImgBase(code)] stringByAppendingString:@"_t.jpg"]; }
// Preset (dữ liệu QR đã tải) lưu lại: lần sau nhập lại cùng code thì bỏ qua bộ chọn QR + tải mạng
static NSMutableDictionary *gDataCache; static BOOL gReplay;
static NSString *CachePath(NSString *code) { return [[ImgDir() stringByAppendingPathComponent:ImgBase(code)] stringByAppendingString:@".preset"]; }
static NSData *CacheGet(NSString *code) {
    if (![code isKindOfClass:[NSString class]] || !code.length) return nil;
    NSData *d = gDataCache[code]; if (d.length) return d;
    d = [NSData dataWithContentsOfFile:CachePath(code)];
    if (d.length) { if (!gDataCache) gDataCache = [NSMutableDictionary dictionary]; gDataCache[code] = d; return d; }
    return nil;
}
static void CachePut(NSString *code, NSData *d) {
    if (![code isKindOfClass:[NSString class]] || !code.length || ![d isKindOfClass:[NSData class]] || !d.length) return;
    if (!gDataCache) gDataCache = [NSMutableDictionary dictionary];
    gDataCache[code] = d; [d writeToFile:CachePath(code) atomically:YES];
}
static void CacheDrop(NSString *code) {
    if (![code isKindOfClass:[NSString class]]) return;
    [gDataCache removeObjectForKey:code]; [[NSFileManager defaultManager] removeItemAtPath:CachePath(code) error:nil];
}
// Ảnh người dùng chọn: xoay đúng chiều + thu về tối đa maxSide px (decode 1 lần, dùng cho mọi layer/Scene)
static UIImage *NormImage(NSData *d, CGFloat maxSide) {
    UIImage *u = [UIImage imageWithData:d]; if (!u) return nil;
    CGSize sz = u.size; CGFloat k = MIN((CGFloat)1, maxSide / MAX(MAX(sz.width, sz.height), (CGFloat)1));
    if (k >= 1 && u.imageOrientation == UIImageOrientationUp) return u;
    CGSize ns = CGSizeMake(MAX((CGFloat)1, floor(sz.width * k)), MAX((CGFloat)1, floor(sz.height * k)));
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 1; f.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:ns format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) { [u drawInRect:CGRectMake(0, 0, ns.width, ns.height)]; }];
}
static void ImgRemove(NSString *code) {
    if (![code isKindOfClass:[NSString class]]) return;
    [[NSFileManager defaultManager] removeItemAtPath:CachePath(code) error:nil]; [gDataCache removeObjectForKey:code];
    [[NSFileManager defaultManager] removeItemAtPath:ImgPath(code) error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:ThumbPath(code) error:nil];
}
static void SaveImg(NSString *code, NSData *img) {
    if (!code.length || !img.length) return;
    UIImage *ui = [UIImage imageWithData:img]; if (!ui) return;
    CGFloat pw = ui.size.width * ui.scale, ph = ui.size.height * ui.scale;
    CGFloat k = MIN(1.0, 1280.0 / MAX(MAX(pw, ph), 1));
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 1; f.opaque = YES;
    UIImage *big = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(pw * k, ph * k) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [UIColor.blackColor setFill]; UIRectFill(CGRectMake(0, 0, pw * k, ph * k)); [ui drawInRect:CGRectMake(0, 0, pw * k, ph * k)];
    }];
    [UIImageJPEGRepresentation(big, 0.9) writeToFile:ImgPath(code) atomically:YES];
    UIGraphicsImageRendererFormat *f2 = [UIGraphicsImageRendererFormat defaultFormat]; f2.scale = 2; f2.opaque = YES;
    UIImage *th = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(44, 44) format:f2] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [UIColor.blackColor setFill]; UIRectFill(CGRectMake(0, 0, 44, 44));
        CGFloat m = MAX(pw, ph) ?: 1, w = pw / m * 44, h = ph / m * 44;
        [ui drawInRect:CGRectMake((44 - w) / 2, (44 - h) / 2, w, h)];
    }];
    [UIImageJPEGRepresentation(th, 0.85) writeToFile:ThumbPath(code) atomically:YES];
}
static void HistAdd(NSString *code, long long scene) {
    return;   // đã bỏ lịch sử
    if (![code isKindOfClass:[NSString class]] || !code.length) return;
    NSMutableDictionary *e = HistFind(code);
    if (e) { e[@"n"] = @([e[@"n"] integerValue] + 1); [gHist removeObject:e]; }
    else e = [@{@"code": code, @"n": @1} mutableCopy];
    e[@"ts"] = @([[NSDate date] timeIntervalSince1970]); e[@"scene"] = @(scene);
    [gHist insertObject:e atIndex:0];
    while (gHist.count > 500) { ImgRemove(gHist.lastObject[@"code"]); [gHist removeLastObject]; }
    if ([gLastImgCode isEqualToString:code] && gLastImg) SaveImg(code, gLastImg);
    HistSave();
}
static void HistAddOut(NSString *code, long long scene, id img) {
    HistAdd(code, scene);
    NSMutableDictionary *e = HistFind(code); if (e) { e[@"out"] = @YES; HistSave(); }
    NSData *d = [img isKindOfClass:[NSData class]] ? img : ([img isKindOfClass:[UIImage class]] ? UIImageJPEGRepresentation(img, 0.95) : nil);
    if (d) SaveImg(code, d);
}
static NSString *ReadCode(NSData *img) {
    id m = gMgr;
    if (!m) {
        static id solo; static dispatch_once_t once;
        dispatch_once(&once, ^{ Class c = NSClassFromString(@"QRCodeManager"); if (c) { @try { solo = [[c alloc] init]; } @catch (NSException *e) {} } });
        m = solo;
    }
    NSString *code = nil;
    SEL rs = NSSelectorFromString(@"readQRCode:");
    if (m && [m respondsToSelector:rs]) {
        @try { id r = ((id (*)(id, SEL, id))objc_msgSend)(m, rs, img); if ([r isKindOfClass:[NSString class]]) code = r; } @catch (NSException *e) {}
    }
    if (!code.length) {
        CIImage *ci = [[CIImage alloc] initWithData:img];
        CIDetector *d = ci ? [CIDetector detectorOfType:CIDetectorTypeQRCode context:nil options:@{CIDetectorAccuracy: CIDetectorAccuracyHigh}] : nil;
        for (CIFeature *f in [d featuresInImage:ci]) if ([f isKindOfClass:[CIQRCodeFeature class]]) { code = ((CIQRCodeFeature *)f).messageString; break; }
    }
    if (!code.length) {   // dự phòng: Vision đọc được cả QR mờ / nghiêng mà CIDetector bỏ sót
        static dispatch_once_t vo; dispatch_once(&vo, ^{ [[NSBundle bundleWithPath:@"/System/Library/Frameworks/Vision.framework"] load]; });
        Class hc = NSClassFromString(@"VNImageRequestHandler"), rc = NSClassFromString(@"VNDetectBarcodesRequest");
        if (hc && rc && img.length) {
            @try {
                id req = [[rc alloc] init]; id h = [[hc alloc] initWithData:img options:@{}]; NSError *er = nil;
                ((BOOL (*)(id, SEL, NSArray *, NSError **))objc_msgSend)(h, NSSelectorFromString(@"performRequests:error:"), @[req], &er);
                for (id o in (NSArray *)[req valueForKey:@"results"]) { NSString *p = [o valueForKey:@"payloadStringValue"]; if (p.length) { code = p; break; } }
            } @catch (NSException *e) {}
        }
    }
    return code.length ? code : nil;
}

static NSString *Desc(id o) {
    if (!o) return @"nil";
    if ([o isKindOfClass:[NSString class]]) { NSString *t = o; return [NSString stringWithFormat:@"NSString(%lu) \"%@\"", (unsigned long)t.length, t.length > 200 ? [t substringToIndex:200] : t]; }
    if ([o isKindOfClass:[NSData class]]) return [NSString stringWithFormat:@"NSData %lu bytes", (unsigned long)[(NSData *)o length]];
    if ([o isKindOfClass:[NSDictionary class]]) return [NSString stringWithFormat:@"NSDictionary keys=%@", [[(NSDictionary *)o allKeys] subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)30, [(NSDictionary *)o count]))]];
    if ([o isKindOfClass:[UIImage class]]) return [NSString stringWithFormat:@"UIImage %@", NSStringFromCGSize([(UIImage *)o size])];
    NSString *d = [o description];
    return [NSString stringWithFormat:@"%@ %@", NSStringFromClass([o class]), d.length > 160 ? [d substringToIndex:160] : d];
}
struct NDBlkDesc { unsigned long reserved, size; };
struct NDBlk { void *isa; int flags; int reserved; void *invoke; struct NDBlkDesc *desc; };
static const char *BlockSig(id blk) {
    if (!blk) return NULL;
    struct NDBlk *b = (__bridge struct NDBlk *)blk;
    if (!(b->flags & (1 << 30))) return NULL;
    uint8_t *p = (uint8_t *)b->desc + 2 * sizeof(unsigned long);
    if (b->flags & (1 << 25)) p += 2 * sizeof(void *);
    return *(const char **)p;
}
static unsigned long long IvarU64(id o, const char *name) {
    Ivar iv = class_getInstanceVariable([o class], name);
    if (!iv) return ULLONG_MAX;
    return *(unsigned long long *)((uint8_t *)(__bridge void *)o + ivar_getOffset(iv));
}
static void After(double s, void (^b)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(s * NSEC_PER_SEC)), dispatch_get_main_queue(), b);
}
@interface NDWait : NSObject { @public BOOL (^cond)(void); void (^done)(BOOL); NSDate *end; }
- (void)tick;
@end
@implementation NDWait
- (void)tick {
    if (cond()) { done(YES); return; }
    if (end.timeIntervalSinceNow < 0) { done(NO); return; }
    [self performSelector:@selector(tick) withObject:nil afterDelay:0.004];
}
@end
static void WaitFor(BOOL (^cond)(void), NSTimeInterval timeout, void (^done)(BOOL ok)) {
    NDWait *w = [NDWait new];
    w->cond = cond; w->done = done; w->end = [NSDate dateWithTimeIntervalSinceNow:timeout];
    [w tick];
}

static IMP o_read, o_sel, o_imp, o_new, o_start, o_setDel, o_apInit;
static id h_read(id self, SEL _cmd, id a) {
    id r = ((id (*)(id, SEL, id))o_read)(self, _cmd, a);
    Log([NSString stringWithFormat:@"[QR] readQRCode: arg=%@ -> %@", Desc(a), Desc(r)]);
    return r;
}
static void h_sel(id self, SEL _cmd, id a, id b) {
    if ([a isKindOfClass:[NSString class]] && [b isKindOfClass:[NSData class]]) { gLastImgCode = a; gLastImg = b; }
    Log([NSString stringWithFormat:@"[QR] selectedCode:%@ withImageData:%@", Desc(a), Desc(b)]);
    ((void (*)(id, SEL, id, id))o_sel)(self, _cmd, a, b);
}
static void h_imp(id self, SEL _cmd, id a, id b) {
    Log([NSString stringWithFormat:@"[QR] importedData:%@ code:%@ | sceneIndex=%lld", Desc(a), Desc(b), Num(self, @"sceneIndex")]);
    if ([b isKindOfClass:[NSString class]]) HistAdd(b, Num(self, @"sceneIndex") + 1);
    if (!gReplay && [a isKindOfClass:[NSData class]]) CachePut(b, a);
    ((void (*)(id, SEL, id, id))o_imp)(self, _cmd, a, b);
}
static void h_new(id self, SEL _cmd, id a, id b, long long q) {
    Log([NSString stringWithFormat:@"[QR] importNewPreset keyFrameAction:%@ qrDurationInFrames:%lld | sceneIndex=%lld", Desc(b), q, Num(self, @"sceneIndex")]);
    ((void (*)(id, SEL, id, id, long long))o_new)(self, _cmd, a, b, q);
}
// Chế độ bulk: bỏ qua hộp hỏi co giãn, nhập thẳng với "Trùng khớp"
static void h_start(id self, SEL _cmd, id a) {
    Log([NSString stringWithFormat:@"[QR] startImport:%@ | bulk=%d", Desc(a), (int)(gBulk && self == gBulkWiz)]);
    if (gBulk && o_new && self == gBulkWiz && [a isKindOfClass:[NSDictionary class]]) {
        long long dur = 0;
        SEL g = NSSelectorFromString(@"getQRDurationInFrames:");
        if ([self respondsToSelector:g]) dur = ((long long (*)(id, SEL, id))objc_msgSend)(self, g, a);
        if (dur <= 0) dur = [a[@"maxFrames"] longLongValue];
        @try {
            ((void (*)(id, SEL, id, id, long long))o_new)(self, NSSelectorFromString(@"importNewPreset:keyFrameAction:qrDurationInFrames:"), a, kFit, dur);
        } @catch (NSException *e) { Log([NSString stringWithFormat:@"[bulk] importNewPreset lỗi: %@", e]); }
        gBulkDone = YES;
        return;
    }
    ((void (*)(id, SEL, id))o_start)(self, _cmd, a);
}
static void h_setDel(id self, SEL _cmd, id d) {
    if (d) gMgr = self;
    ((void (*)(id, SEL, id))o_setDel)(self, _cmd, d);
}
static id h_apInit(id self, SEL _cmd, id ctx, id valid, id picked) {
    gValidQR = [valid copy]; gPickedQR = [picked copy];
    const char *sg = BlockSig(picked);
    Log([NSString stringWithFormat:@"[QR] picker init pickedQR sig=%s", sg ? sg : "?"]);
    return ((id (*)(id, SEL, id, id, id))o_apInit)(self, _cmd, ctx, valid, picked);
}
// Khi người dùng thay ảnh ở bảng của app, tự thay luôn các layer ảnh còn lại
static void (^gCapCB)(UIImage *img);
static id h_setup(id self, SEL _cmd, id image, unsigned long long num, long long type, BOOL clear) {
    id ret = ((SetupFn)o_setup)(self, _cmd, image, num, type, clear);
    if (!gArm || gFilling || ![image isKindOfClass:[UIImage class]]) return ret;
    gFilling = YES; gArm = NO; UIImage *im0 = image;
    // thay từng layer một (có nghỉ giữa các layer) để engine kịp nạp, thay cùng lúc dễ làm hình bị lỗi
    FillLayersAsync(self, image, num, type, clear, StepGap(), ^(NSDictionary *r) {
        gFilling = NO;
        void (^cb)(UIImage *) = gCapCB; gCapCB = nil;
        if (cb) { cb(im0); return; }
        ArmDone(r);
    });
    return ret;
}
static IMP o_pm1, o_pm2, o_oneTime, o_impConf;
static void h_pm1(id self, SEL _cmd, id a, id b) { if (gBulk) { Log([NSString stringWithFormat:@"[bulk] chặn showPopupMessage: %@", Desc(a)]); return; } ((void (*)(id, SEL, id, id))o_pm1)(self, _cmd, a, b); }
static void h_pm2(id self, SEL _cmd, id a, id b) { if (gBulk) { Log([NSString stringWithFormat:@"[bulk] chặn showPopupMessage: %@", Desc(a)]); return; } ((void (*)(id, SEL, id, id))o_pm2)(self, _cmd, a, b); }
static void h_oneTime(id self, SEL _cmd) { if (gBulk) { Log(@"[bulk] chặn popup hướng dẫn"); return; } ((void (*)(id, SEL))o_oneTime)(self, _cmd); }
static BOOL h_impConf(id self, SEL _cmd) { if (gBulk) return NO; return ((BOOL (*)(id, SEL))o_impConf)(self, _cmd); }
static void h_shareCode(id self, SEL _cmd, id a) {
    Log([NSString stringWithFormat:@"[QR] shareQRCode:%@ | exporting=%d", Desc(a), (int)gExporting]);
    if (gExporting && [a isKindOfClass:[NSString class]] && !gExpCode) gExpCode = a;
    ((void (*)(id, SEL, id))o_shareCode)(self, _cmd, a);
}
static void h_shareImg(id self, SEL _cmd, id img, id code) {
    Log([NSString stringWithFormat:@"[QR] shareQRImage:%@ forCode:%@ | exporting=%d", Desc(img), Desc(code), (int)gExporting]);
    if (gExporting) { // đang tạo code hàng loạt: chỉ ghi lại code + ảnh, không bật bảng chia sẻ
        if ([code isKindOfClass:[NSString class]]) gExpCode = code;
        gExpImg = img; return;
    }
    ((void (*)(id, SEL, id, id))o_shareImg)(self, _cmd, img, code);
}
static void h_savePlist(id self, SEL _cmd, id code, id desc) {
    Log([NSString stringWithFormat:@"[QR] saveCodeToPlist:%@ desc:%@ | exporting=%d", Desc(code), Desc(desc), (int)gExporting]);
    if (gExporting && [code isKindOfClass:[NSString class]] && !gExpCode) gExpCode = code;
    ((void (*)(id, SEL, id, id))o_savePlist)(self, _cmd, code, desc);
}
static void InstallSetupHook(void) {
    if (gSetupHooked) return;
    Class c = objc_getClass("MultiLayerEngine");
    SEL sel = NSSelectorFromString(@"setupImage:layerNum:layerType:clearMask:");
    Method m = c ? class_getInstanceMethod(c, sel) : NULL;
    if (!m || method_getNumberOfArguments(m) != 6) { Log(@"hook setupImage: không thấy hàm"); return; }
    char rt[32], t[32];
    method_getReturnType(m, rt, 32);
    if (rt[0] != '@') { Log([NSString stringWithFormat:@"hook setupImage: kiểu trả về lạ (%s)", rt]); return; }
    for (unsigned i = 2; i < 6; i++) {
        method_getArgumentType(m, i, t, 32);
        if (t[0] == 'f' || t[0] == 'd' || t[0] == '{') { Log(@"hook setupImage: kiểu tham số lạ"); return; }
    }
    o_setup = method_setImplementation(m, (IMP)h_setup);
    gSetupHooked = YES;
    Log([NSString stringWithFormat:@"hook setupImage ok: %s", method_getTypeEncoding(m)]);
    { Method mv = class_getInstanceMethod(c, NSSelectorFromString(@"setupVideoLayer:forLayer:withInitialVolume:multiCheck:"));
      const char *te = mv ? method_getTypeEncoding(mv) : NULL;
      if (mv && te && !strncmp(te, "@40@0:8@16Q24f32B36", 19) && !o_vid) { o_vid = method_setImplementation(mv, (IMP)h_vid); Log(@"hook setupVideoLayer ok"); }
      else Log([NSString stringWithFormat:@"hook setupVideoLayer: không dùng được (%s)", te ?: "không thấy"]); }
}
// Đo thời gian từng bước của "Tạo" để biết thời gian đang tốn ở đâu (xem trong Nhật ký)
static int gFdHits; // số lần ép fps khi xuất
static void ExportBannerUpdate(float p);
static void ExportBannerHide(void);
static IMP o_ex0, o_ex1, o_ex2, o_ex3;
static void h_ex0(id self, SEL _cmd, float p) { ExportBannerUpdate(p); ((void (*)(id, SEL, float))o_ex0)(self, _cmd, p); }
static void h_ex1(id self, SEL _cmd) { ExportBannerHide(); ((void (*)(id, SEL))o_ex1)(self, _cmd); }
static void h_ex2(id self, SEL _cmd) { ExportBannerHide(); ((void (*)(id, SEL))o_ex2)(self, _cmd); }
static void h_ex3(id self, SEL _cmd, id a) { ExportBannerHide(); ((void (*)(id, SEL, id))o_ex3)(self, _cmd, a); }
static IMP o_tm0, o_tm1, o_tm2, o_tm3, o_tm4; static CFAbsoluteTime gTm0;
static void TmLog(const char *n) { if (gBulk) Log([NSString stringWithFormat:@"[tạo] %@ +%.2fs", [NSString stringWithUTF8String:n] ?: @"?", gTm0 ? CFAbsoluteTimeGetCurrent() - gTm0 : 0.0]); }
// Đo bên trong bước dựng video của engine: bao nhiêu khung, mỗi hàm tốn bao lâu, chạy ở luồng nào
static IMP o_e1, o_e2, o_e3, o_e4, o_e5; static double gEt[4]; static int gEn[4]; static BOOL gEbg[4];
#define ENG_TIMED(IDX, FN, OIMP) static void FN(id self, SEL _cmd, long long f) { CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent(); ((void (*)(id, SEL, long long))OIMP)(self, _cmd, f); gEt[IDX] += CFAbsoluteTimeGetCurrent() - t0; gEn[IDX]++; if (![NSThread isMainThread]) gEbg[IDX] = YES; }
ENG_TIMED(0, h_e1, o_e1) ENG_TIMED(1, h_e2, o_e2) ENG_TIMED(2, h_e3, o_e3) ENG_TIMED(3, h_e4, o_e4)
static void TmLog(const char *n);
static void h_e5(id self, SEL _cmd, CMTime d, id ft, id comp) { TmLog("cleanupWriters (bắt đầu)"); ((void (*)(id, SEL, CMTime, id, id))o_e5)(self, _cmd, d, ft, comp); }
static IMP o_e6, o_e7;
// prepLayersForCreate luôn tốn đúng 1.00s -> nghi có lệnh chờ cố định. Bắt các lệnh ngủ/chờ của Foundation trong lúc nó chạy và rút ngắn.
// ====== Chặn các lệnh chờ ở tầng C (sleep/semaphore/...) của app trong lúc prepLayersForCreate, kiểu fishhook ======
static BOOL gInPrep;
typedef struct { const char *name; void *repl; void **orig; } NDRb;
static const struct mach_header *gOwnHdr;
static void ND_RbSection(const struct section_64 *sec, intptr_t slide, const struct nlist_64 *symtab, const char *strtab, const uint32_t *ind, NDRb *rb, int n, BOOL isConst) {
    const uint32_t *isym = ind + sec->reserved1;
    void **bind = (void **)((uintptr_t)slide + sec->addr);
    size_t cnt = sec->size / sizeof(void *); BOOL prot = NO;
    for (size_t i = 0; i < cnt; i++) {
        uint32_t si = isym[i];
        if (si == INDIRECT_SYMBOL_ABS || si == INDIRECT_SYMBOL_LOCAL || si == (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) continue;
        const char *nm = strtab + symtab[si].n_un.n_strx; if (nm[0] != '_') continue; nm++;
        for (int k = 0; k < n; k++) {
            if (strcmp(nm, rb[k].name)) continue;
            if (bind[i] == rb[k].repl) continue;
            if (isConst && !prot) { prot = YES; uintptr_t pg = (uintptr_t)bind & ~(uintptr_t)(getpagesize() - 1); if (mprotect((void *)pg, (uintptr_t)bind + sec->size - pg, PROT_READ | PROT_WRITE) != 0) return; }
            if (rb[k].orig && !*rb[k].orig) *rb[k].orig = bind[i];
            bind[i] = rb[k].repl;
        }
    }
}
static void ND_RbImage(const struct mach_header *h, intptr_t slide, NDRb *rb, int n) {
    if (!h || h->magic != MH_MAGIC_64 || h == gOwnHdr) return;
    Dl_info di; if (!dladdr(h, &di) || !di.dli_fname || !strstr(di.dli_fname, ".app/")) return;
    const struct mach_header_64 *mh = (const struct mach_header_64 *)h;
    const struct segment_command_64 *link = NULL; const struct symtab_command *st = NULL; const struct dysymtab_command *dst = NULL;
    uintptr_t cur = (uintptr_t)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, cur += ((const struct load_command *)cur)->cmdsize) {
        const struct load_command *lc = (const struct load_command *)cur;
        if (lc->cmd == LC_SEGMENT_64) { const struct segment_command_64 *sg = (const void *)lc; if (!strcmp(sg->segname, "__LINKEDIT")) link = sg; }
        else if (lc->cmd == LC_SYMTAB) st = (const void *)lc; else if (lc->cmd == LC_DYSYMTAB) dst = (const void *)lc;
    }
    if (!link || !st || !dst || !dst->nindirectsyms) return;
    uintptr_t base = (uintptr_t)slide + link->vmaddr - link->fileoff;
    const struct nlist_64 *symtab = (const void *)(base + st->symoff); const char *strtab = (const char *)(base + st->stroff); const uint32_t *ind = (const void *)(base + dst->indirectsymoff);
    cur = (uintptr_t)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, cur += ((const struct load_command *)cur)->cmdsize) {
        const struct load_command *lc = (const struct load_command *)cur; if (lc->cmd != LC_SEGMENT_64) continue;
        const struct segment_command_64 *sg = (const void *)lc;
        BOOL isConst = !strcmp(sg->segname, "__DATA_CONST"); if (!isConst && strcmp(sg->segname, "__DATA")) continue;
        const struct section_64 *sec = (const void *)(sg + 1);
        for (uint32_t j = 0; j < sg->nsects; j++, sec++) { uint32_t t = sec->flags & SECTION_TYPE; if (t == S_LAZY_SYMBOL_POINTERS || t == S_NON_LAZY_SYMBOL_POINTERS) ND_RbSection(sec, slide, symtab, strtab, ind, rb, n, isConst); }
    }
}
static BOOL InPrepMain(void) { return gInPrep && gBulk && pthread_main_np(); }
static const double kCCut = 0.04;
static int (*o_usleep)(useconds_t); static unsigned (*o_sleep)(unsigned); static int (*o_nanosleep)(const struct timespec *, struct timespec *);
static long (*o_semw)(dispatch_semaphore_t, dispatch_time_t); static long (*o_grpw)(dispatch_group_t, dispatch_time_t);
static int (*o_cndt)(pthread_cond_t *, pthread_mutex_t *, const struct timespec *);
static int h_usleep(useconds_t us) { if (InPrepMain() && us > kCCut * 1e6) { Log([NSString stringWithFormat:@"[chờ] usleep %.2fs -> %.2f", us / 1e6, kCCut]); us = (useconds_t)(kCCut * 1e6); } return o_usleep(us); }
static unsigned h_sleep(unsigned sec) { if (InPrepMain() && sec > 0) { Log([NSString stringWithFormat:@"[chờ] sleep %us -> %.2f", sec, kCCut]); usleep((useconds_t)(kCCut * 1e6)); return 0; } return o_sleep(sec); }
static int h_nanosleep(const struct timespec *rq, struct timespec *rm) {
    if (InPrepMain() && rq) { double d = rq->tv_sec + rq->tv_nsec / 1e9; if (d > kCCut) { Log([NSString stringWithFormat:@"[chờ] nanosleep %.2fs -> %.2f", d, kCCut]); struct timespec t = {0, (long)(kCCut * 1e9)}; return o_nanosleep(&t, rm); } }
    return o_nanosleep(rq, rm);
}
static long h_semw(dispatch_semaphore_t s, dispatch_time_t t) {
    if (!InPrepMain() || t == DISPATCH_TIME_NOW) return o_semw(s, t);
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent(); BOOL cut = (t != DISPATCH_TIME_FOREVER);
    long r = o_semw(s, cut ? dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCCut * NSEC_PER_SEC)) : t); double d = CFAbsoluteTimeGetCurrent() - t0;
    if (d > 0.02) Log([NSString stringWithFormat:@"[chờ] semaphore_wait %.2fs %@%@", d, r ? @"hết giờ" : @"được báo", cut ? @" (đã rút timeout)" : @" (chờ vô hạn, không rút)"]);
    return r;
}
static long h_grpw(dispatch_group_t g, dispatch_time_t t) {
    if (!InPrepMain() || t == DISPATCH_TIME_NOW) return o_grpw(g, t);
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent(); BOOL cut = (t != DISPATCH_TIME_FOREVER);
    long r = o_grpw(g, cut ? dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCCut * NSEC_PER_SEC)) : t); double d = CFAbsoluteTimeGetCurrent() - t0;
    if (d > 0.02) Log([NSString stringWithFormat:@"[chờ] group_wait %.2fs %@%@", d, r ? @"hết giờ" : @"được báo", cut ? @" (đã rút timeout)" : @" (chờ vô hạn, không rút)"]);
    return r;
}
static int h_cndt(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *ab) {
    if (!InPrepMain() || !ab) return o_cndt(c, m, ab);
    struct timeval tv; gettimeofday(&tv, NULL); struct timespec ts; ts.tv_sec = tv.tv_sec; ts.tv_nsec = tv.tv_usec * 1000 + (long)(kCCut * 1e9); if (ts.tv_nsec >= 1000000000L) { ts.tv_sec++; ts.tv_nsec -= 1000000000L; }
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent(); int r = o_cndt(c, m, &ts); double d = CFAbsoluteTimeGetCurrent() - t0;
    if (d > 0.02) Log([NSString stringWithFormat:@"[chờ] cond_timedwait %.2fs %@ (đã rút timeout)", d, r ? @"hết giờ" : @"được báo"]);
    return r;
}
static void CWaitHooksInstall(void) {
    static BOOL done; if (done) return; done = YES;
    Dl_info di; if (dladdr((void *)&CWaitHooksInstall, &di)) gOwnHdr = (const struct mach_header *)di.dli_fbase;
    static NDRb rb[6];
    rb[0] = (NDRb){"usleep", (void *)h_usleep, (void **)&o_usleep}; rb[1] = (NDRb){"sleep", (void *)h_sleep, (void **)&o_sleep}; rb[2] = (NDRb){"nanosleep", (void *)h_nanosleep, (void **)&o_nanosleep};
    rb[3] = (NDRb){"dispatch_semaphore_wait", (void *)h_semw, (void **)&o_semw}; rb[4] = (NDRb){"dispatch_group_wait", (void *)h_grpw, (void **)&o_grpw}; rb[5] = (NDRb){"pthread_cond_timedwait", (void *)h_cndt, (void **)&o_cndt};
    uint32_t cnt = _dyld_image_count(), hit = 0;
    for (uint32_t i = 0; i < cnt; i++) { ND_RbImage(_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i), rb, 6); }
    for (int k = 0; k < 6; k++) if (*rb[k].orig) hit++;
    // hàm nào app không gọi trực tiếp thì orig còn trống -> lấy bản gốc để hook không bao giờ gọi NULL
    if (!o_usleep) o_usleep = dlsym(RTLD_DEFAULT, "usleep"); if (!o_sleep) o_sleep = dlsym(RTLD_DEFAULT, "sleep"); if (!o_nanosleep) o_nanosleep = dlsym(RTLD_DEFAULT, "nanosleep");
    if (!o_semw) o_semw = dlsym(RTLD_DEFAULT, "dispatch_semaphore_wait"); if (!o_grpw) o_grpw = dlsym(RTLD_DEFAULT, "dispatch_group_wait"); if (!o_cndt) o_cndt = dlsym(RTLD_DEFAULT, "pthread_cond_timedwait");
    Log([NSString stringWithFormat:@"[chờ] chặn lệnh chờ C: %u/6 hàm được app gọi trực tiếp", hit]);
}

// Tìm xem địa chỉ code thuộc hàm ObjC nào của Video Star (để biết vòng chờ nằm ở đâu)
static NSString *NDWhere(uintptr_t ra) {
    static const char *cls[] = {"MultiLayerEngine", "MultiLayerWizEffectVC", "MultiLayerNavController", "VideoReviewEditVC", NULL};
    uintptr_t best = 0; NSString *name = nil;
    for (int i = 0; cls[i]; i++) {
        Class c = objc_getClass(cls[i]); if (!c) continue;
        for (int meta = 0; meta < 2; meta++) {
            Class k = meta ? object_getClass(c) : c; unsigned n = 0; Method *ms = class_copyMethodList(k, &n);
            for (unsigned j = 0; j < n; j++) { uintptr_t ip = (uintptr_t)method_getImplementation(ms[j]); if (ip <= ra && ip > best) { best = ip; name = [NSString stringWithFormat:@"%c[%s %@]+%lu", meta ? '+' : '-', cls[i], NSStringFromSelector(method_getName(ms[j])), (unsigned long)(ra - ip)]; } }
            free(ms);
        }
    }
    if (name && ra - best > 0x6000) name = nil;
    if (!name) { Dl_info di; if (dladdr((void *)ra, &di) && di.dli_fname) name = [NSString stringWithFormat:@"%s+0x%lx", strrchr(di.dli_fname, '/') ? strrchr(di.dli_fname, '/') + 1 : di.dli_fname, (unsigned long)(ra - (uintptr_t)di.dli_fbase)]; }
    return name ?: @"?";
}
static void NDLogStack(const char *tag) {
    static int shown; if (shown >= 3) return; shown++;
    NSArray *a = [NSThread callStackReturnAddresses]; NSMutableString *o = [NSMutableString stringWithFormat:@"[chờ] %s gọi từ:", tag];
    for (NSUInteger i = 1; i < a.count && i < 9; i++) [o appendFormat:@"\n   %@", NDWhere([a[i] unsignedLongValue])];
    Log(o);
}
static IMP o_sl1, o_sl2, o_sl3; static const double kSleepCut = 0.03; static int gSlCnt; static double gSlSaved;
static void h_sl1(id self, SEL _cmd, double t) {
    if (gInPrep && gBulk && t > kSleepCut) { NDLogStack("NSThread sleep"); gSlCnt++; gSlSaved += t - kSleepCut; t = kSleepCut; }
    ((void (*)(id, SEL, double))o_sl1)(self, _cmd, t);
}
static void h_sl2(id self, SEL _cmd, NSDate *d) {
    if (gInPrep && gBulk) { double t = d.timeIntervalSinceNow; if (t > kSleepCut) { Log([NSString stringWithFormat:@"[chờ] NSThread sleepUntilDate (%.2fs) -> rút còn %.2f", t, kSleepCut]); d = [NSDate dateWithTimeIntervalSinceNow:kSleepCut]; } }
    ((void (*)(id, SEL, id))o_sl2)(self, _cmd, d);
}
static void h_sl3(id self, SEL _cmd, NSDate *d) {
    if (gInPrep && gBulk) { double t = d.timeIntervalSinceNow; if (t > kSleepCut) { Log([NSString stringWithFormat:@"[chờ] NSRunLoop runUntilDate (%.2fs) -> rút còn %.2f", t, kSleepCut]); d = [NSDate dateWithTimeIntervalSinceNow:kSleepCut]; } }
    ((void (*)(id, SEL, id))o_sl3)(self, _cmd, d);
}
static void HookClassM(Class c, SEL sel, IMP imp, IMP *store) { Method m = class_getClassMethod(c, sel); if (m) *store = method_setImplementation(m, imp); }
static void SleepHooksInstall(void) {
    static BOOL done; if (done) return; done = YES;
    HookClassM([NSThread class], @selector(sleepForTimeInterval:), (IMP)h_sl1, &o_sl1);
    HookClassM([NSThread class], @selector(sleepUntilDate:), (IMP)h_sl2, &o_sl2);
    Method m = class_getInstanceMethod([NSRunLoop class], @selector(runUntilDate:)); if (m) o_sl3 = method_setImplementation(m, (IMP)h_sl3);
}
// Giả thuyết: prepLayersForCreate chờ "asset đã nạp" của từng lớp; lớp trống không có asset nên không bao giờ "đã nạp" -> chờ hết thời gian chờ tối đa.
// Lớp không có asset thì không có gì để chờ -> báo đã nạp xong.
static IMP o_ahl; static unsigned char gAhlSeen[256]; static int gAhlSkipped; static double gAhlT0[256], gAhlT1[256]; static NSString *gAhlWhat[256];
static BOOL h_ahl(id self, SEL _cmd, unsigned long long n) {
    BOOL r = ((BOOL (*)(id, SEL, unsigned long long))o_ahl)(self, _cmd, n);
    if (!gInPrep || !gBulk || n > 255) return r;
    double now = CFAbsoluteTimeGetCurrent(); if (!gAhlT0[n]) gAhlT0[n] = now;
    id a = nil;
    if (!r || !gAhlWhat[n]) a = ((id (*)(id, SEL, unsigned long long))objc_msgSend)(self, NSSelectorFromString(@"assetForLayer:"), n);
    if (!gAhlWhat[n]) {
        NSString *d = a ? NSStringFromClass([a class]) : @"trống";
        if ([a respondsToSelector:@selector(URL)]) { NSURL *u = [a performSelector:@selector(URL)]; if ([u isKindOfClass:[NSURL class]]) d = [d stringByAppendingFormat:@" %@", u.lastPathComponent]; }
        gAhlWhat[n] = d;
    }
    if (!r && !a) { gAhlSkipped++; gAhlSeen[n] = 1; r = YES; }
    if (r && !gAhlT1[n]) gAhlT1[n] = now;
    return r;
}
static void h_e6(id self, SEL _cmd) { memset(gAhlSeen, 0, sizeof gAhlSeen); memset(gAhlT0, 0, sizeof gAhlT0); memset(gAhlT1, 0, sizeof gAhlT1); for (int i = 0; i < 256; i++) gAhlWhat[i] = nil; gAhlSkipped = 0; gSlCnt = 0; gSlSaved = 0; TmLog("prepLayersForCreate (vào)"); SleepHooksInstall(); CWaitHooksInstall(); gInPrep = YES; ((void (*)(id, SEL))o_e6)(self, _cmd); gInPrep = NO; TmLog("prepLayersForCreate (ra)"); Log([NSString stringWithFormat:@"[chờ] rút %d lần ngủ (tiết kiệm tối đa %.1fs), bỏ chờ lớp trống %d lần", gSlCnt, gSlSaved, gAhlSkipped]);
    for (int i = 0; i < 256; i++) if (gAhlT0[i]) Log([NSString stringWithFormat:@"[nạp] lớp %d (%@): %@", i, gAhlWhat[i] ?: @"?", gAhlT1[i] ? [NSString stringWithFormat:@"xong sau %.2fs", gAhlT1[i] - gAhlT0[i]] : @"CHƯA xong khi thoát"]);
}
static void h_e7(id self, SEL _cmd) { TmLog(![NSThread isMainThread] ? "previewRendered (luồng nền)" : "previewRendered (luồng chính)"); ((void (*)(id, SEL))o_e7)(self, _cmd); }
static void EngDump(void) {
    if (!gBulk) { memset(gEt, 0, sizeof gEt); memset(gEn, 0, sizeof gEn); memset(gEbg, 0, sizeof gEbg); return; }
    const char *nm[4] = {"renderLayersAtFrame", "compositeLayersAtFrame", "syncCompositeLayersAtFrame", "asyncCompositeLayersAtFrame"};
    for (int i = 0; i < 4; i++) if (gEn[i]) Log([NSString stringWithFormat:@"[tạo] %s: %d lần, tổng %.2fs (%.0f ms/lần) %@", nm[i], gEn[i], gEt[i], gEt[i] * 1000 / gEn[i], gEbg[i] ? @"luồng nền" : @"luồng chính"]);
    memset(gEt, 0, sizeof gEt); memset(gEn, 0, sizeof gEn); memset(gEbg, 0, sizeof gEbg);
}
static void h_tm0(id self, SEL _cmd) { gTm0 = CFAbsoluteTimeGetCurrent(); TmLog("startCreate"); ((void (*)(id, SEL))o_tm0)(self, _cmd); }
static void h_tm1(id self, SEL _cmd) { TmLog("createStepTwo"); ((void (*)(id, SEL))o_tm1)(self, _cmd); }
static void h_tm2(id self, SEL _cmd) { TmLog("showPreview"); ((void (*)(id, SEL))o_tm2)(self, _cmd); }
static void h_tm3(id self, SEL _cmd, id a, id b) {
    TmLog("openPreviewPlayer"); EngDump(); if (gBulk) Log([NSString stringWithFormat:@"[tạo] frameTimes=%@ (%lu)", NSStringFromClass([b class]), (unsigned long)([b respondsToSelector:@selector(count)] ? [(NSArray *)b count] : 0)]);
    ((void (*)(id, SEL, id, id))o_tm3)(self, _cmd, a, b);
}
static void h_tm4(id self, SEL _cmd) { TmLog("closeLoadingProgressView"); ((void (*)(id, SEL))o_tm4)(self, _cmd); }
static void HookQR(const char *cls, NSString *sel, const char *enc, IMP imp, IMP *store) {
    if (*store) return; // đã hook rồi (gọi lại khi thử cài lại)
    Class c = objc_getClass(cls);
    Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(sel)) : NULL;
    if (!m || (enc && strcmp(method_getTypeEncoding(m), enc) != 0)) { Log([NSString stringWithFormat:@"hook skip %s %@ (%s)", cls, sel, m ? method_getTypeEncoding(m) : "không có"]); return; }
    *store = method_setImplementation(m, imp);
}

static IMP o_wDA, o_wLay;
static void h_wDA(id self, SEL _cmd, BOOL a);
static void h_wLay(id self, SEL _cmd);
static void InstallQRRecorder(void) {
    HookQR("QRCodeManager", @"readQRCode:", "@24@0:8@16", (IMP)h_read, &o_read);
    HookQR("QRCodeManager", @"selectedCode:withImageData:", "v32@0:8@16@24", (IMP)h_sel, &o_sel);
    HookQR("QRCodeManager", @"setDelegate:", "v24@0:8@16", (IMP)h_setDel, &o_setDel);
    HookQR("QRCodeManager", @"shareQRCode:", "v24@0:8@16", (IMP)h_shareCode, &o_shareCode);
    HookQR("QRCodeManager", @"shareQRImage:forCode:", "v32@0:8@16@24", (IMP)h_shareImg, &o_shareImg);
    HookQR("QRCodeManager", @"saveCodeToPlist:desc:", "v32@0:8@16@24", (IMP)h_savePlist, &o_savePlist);
    HookQR("MultiLayerWizEffectVC", @"importedData:code:", "v32@0:8@16@24", (IMP)h_imp, &o_imp);
    HookQR("MultiLayerWizEffectVC", @"importNewPreset:keyFrameAction:qrDurationInFrames:", "v40@0:8@16@24q32", (IMP)h_new, &o_new);
    HookQR("MultiLayerWizEffectVC", @"startImport:", "v24@0:8@16", (IMP)h_start, &o_start);
    HookQR("Video_Star.AssetPickerNavigationController", @"initWithContext:validQRCheck:pickedQR:", "@40@0:8@16@?24@?32", (IMP)h_apInit, &o_apInit);
    HookQR("MultiLayerWizEffectVC", @"showPopupMessage:fromButton:", "v32@0:8@16@24", (IMP)h_pm1, &o_pm1);
    HookQR("VideoReviewEditVC", @"showPopupMessage:fromButton:", "v32@0:8@16@24", (IMP)h_pm2, &o_pm2);
    HookQR("VideoReviewEditVC", @"exportProgress:", "v20@0:8f16", (IMP)h_ex0, &o_ex0);
    HookQR("VideoReviewEditVC", @"exportComplete", "v16@0:8", (IMP)h_ex1, &o_ex1);
    HookQR("VideoReviewEditVC", @"exportCancelled", "v16@0:8", (IMP)h_ex2, &o_ex2);
    HookQR("VideoReviewEditVC", @"exportFailed:", "v24@0:8@16", (IMP)h_ex3, &o_ex3);
    HookQR("MultiLayerEngine", @"renderLayersAtFrame:", "v24@0:8q16", (IMP)h_e1, &o_e1);
    HookQR("MultiLayerEngine", @"compositeLayersAtFrame:", "v24@0:8q16", (IMP)h_e2, &o_e2);
    HookQR("MultiLayerEngine", @"syncCompositeLayersAtFrame:", "v24@0:8q16", (IMP)h_e3, &o_e3);
    HookQR("MultiLayerEngine", @"asyncCompositeLayersAtFrame:", "v24@0:8q16", (IMP)h_e4, &o_e4);
    HookQR("MultiLayerEngine", @"assetHasBeenLoadedForLayer:", "B24@0:8Q16", (IMP)h_ahl, &o_ahl);
    HookQR("MultiLayerEngine", @"prepLayersForCreate", "v16@0:8", (IMP)h_e6, &o_e6);
    HookQR("MultiLayerEngine", @"previewRendered", "v16@0:8", (IMP)h_e7, &o_e7);
    HookQR("MultiLayerEngine", @"cleanupVideoAudioWritersWithDuration:frameTimes:completion:", "v56@0:8{?=qiIq}16@40@?48", (IMP)h_e5, &o_e5);
    HookQR("MultiLayerWizEffectVC", @"viewDidAppear:", "v20@0:8B16", (IMP)h_wDA, &o_wDA);
    HookQR("MultiLayerWizEffectVC", @"viewDidLayoutSubviews", "v16@0:8", (IMP)h_wLay, &o_wLay);
    HookQR("MultiLayerWizEffectVC", @"startCreate", "v16@0:8", (IMP)h_tm0, &o_tm0);
    HookQR("MultiLayerWizEffectVC", @"createStepTwo", "v16@0:8", (IMP)h_tm1, &o_tm1);
    HookQR("MultiLayerWizEffectVC", @"showPreview", "v16@0:8", (IMP)h_tm2, &o_tm2);
    HookQR("MultiLayerWizEffectVC", @"openPreviewPlayer:frameTimes:", "v32@0:8@16@24", (IMP)h_tm3, &o_tm3);
    HookQR("MultiLayerWizEffectVC", @"closeLoadingProgressView", "v16@0:8", (IMP)h_tm4, &o_tm4);
    HookQR("MultiLayerWizEffectVC", @"maybeShowOneTimeButtonScrollerPopup", "v16@0:8", (IMP)h_oneTime, &o_oneTime);
    HookQR("MultiLayerWizEffectVC", @"showImportConfirmation", "B16@0:8", (IMP)h_impConf, &o_impConf);
    Log(@"hooks ready");
}

#pragma mark - Core: thay ảnh hàng loạt layer
static id FindEngine(id root) {
    Class ec = NSClassFromString(@"MultiLayerEngine"); if (!ec || !root) return nil;
    NSMutableArray *lvl = [NSMutableArray arrayWithObject:root]; NSMutableSet *seen = [NSMutableSet set];
    for (int depth = 0; depth < 4 && lvl.count; depth++) {
        NSMutableArray *next = [NSMutableArray array];
        for (id o in lvl) {
            NSValue *key = [NSValue valueWithNonretainedObject:o]; if ([seen containsObject:key]) continue; [seen addObject:key];
            for (Class k = [o class]; k && k != [NSObject class]; k = class_getSuperclass(k)) {
                unsigned n = 0; Ivar *iv = class_copyIvarList(k, &n);
                for (unsigned j = 0; j < n; j++) {
                    const char *t = ivar_getTypeEncoding(iv[j]); if (!t || t[0] != '@' || t[1] == '?') continue;
                    id v = nil; @try { v = object_getIvar(o, iv[j]); } @catch (NSException *e) {}
                    if (!v) continue;
                    if ([v isKindOfClass:ec]) { Log([NSString stringWithFormat:@"[engine] thấy ở %@.%s", NSStringFromClass([o class]), ivar_getName(iv[j])]); free(iv); return v; }
                    NSString *cn = NSStringFromClass([v class]);
                    if (![cn hasPrefix:@"NS"] && ![cn hasPrefix:@"__NS"] && ![cn hasPrefix:@"UI"] && ![cn hasPrefix:@"_UI"] && ![cn hasPrefix:@"CA"] && ![cn hasPrefix:@"__"]) [next addObject:v];
                }
                free(iv);
            }
        }
        lvl = next;
    }
    return nil;
}
// 0 rỗng, 1 3D, 2 layer ảnh, 3 loại khác (vẽ/GIF/Zaps/overlay/video), -1 không phải layer
static int Classify(id L) {
    if (![L respondsToSelector:NSSelectorFromString(@"layerNum")]) return -1;
    if (Bool(L, @"isNullLayer")) return 0;
    if (Bool(L, @"is3DLayer")) return 1;
    id g = Obj(L, @"imageGenerator");
    if (!g) return 3;
    if (Obj(g, @"layerDrawing") || Obj(g, @"layerZaps") || Obj(g, @"layerGIF") || Obj(g, @"layerOverlay")) return 3;
    if (Obj(g, @"player") || Obj(g, @"playerItem")) return 3;
    if ([Obj(g, @"asset") isKindOfClass:[AVAsset class]]) return 3;
    return 2;
}
// Lớp màu (nền một màu): ảnh của lớp rất nhỏ hoặc đồng đều một màu -> không được thay media vào
static BOOL NDIsSolid(id L) {
    @try {   // chỉ coi là lớp màu khi ảnh của lớp thật sự rất nhỏ (<=4px); ảnh một màu thì có thể là video chưa tới khung đầu
        id g = Obj(L, @"imageGenerator"); if (!g) return NO;
        id im = Obj(g, @"layerImage"); if (![im isKindOfClass:[UIImage class]]) return NO;
        CGImageRef cg = ((UIImage *)im).CGImage; if (!cg) return NO;
        return CGImageGetWidth(cg) <= 4 && CGImageGetHeight(cg) <= 4;
    } @catch (NSException *e) { return NO; }
}
static BOOL EngHas(id eng, NSString *sel, unsigned long long n) {
    SEL s = NSSelectorFromString(sel);
    Method m = class_getInstanceMethod(object_getClass(eng), s);
    if (!m || method_getNumberOfArguments(m) != 3) return NO;
    char r[16], a[16]; method_getReturnType(m, r, 16); method_getArgumentType(m, 2, a, 16);
    if ((r[0] != 'B' && r[0] != 'c') || (a[0] != 'Q' && a[0] != 'q')) return NO;
    return ((BOOL (*)(id, SEL, unsigned long long))objc_msgSend)(eng, s, n);
}
static void NDPace(NSUInteger n, double gap, void (^each)(NSUInteger), void (^fin)(void)) {
    __block void (^step)(NSUInteger) = nil;
    step = ^(NSUInteger i) {
        if (i >= n) { void (^f)(void) = fin; step = nil; f(); return; }
        @try { each(i); } @catch (NSException *e) { Log([NSString stringWithFormat:@"[fill] lỗi: %@", e]); }
        if (gap <= 0.001) step(i + 1); else After(gap > 0.02 ? gap * (0.75 + arc4random_uniform(50) / 100.0) : gap, ^{ if (step) step(i + 1); });
    };
    step(0);
}
static void NDRefreshPreview(void) {
    UIViewController *wiz = FindVC(NSClassFromString(@"MultiLayerWizEffectVC"), KeyWindow().rootViewController, 0);
    SEL up = NSSelectorFromString(@"updatePreview");
    if (wiz && [wiz respondsToSelector:up]) ((void (*)(id, SEL))objc_msgSend)(wiz, up);
}
static void FillLayersAsync(id engine, id image, unsigned long long srcNum, long long srcType, BOOL clear, double gap, FillDone fin) {
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    SEL setSel = NSSelectorFromString(@"setupImage:layerNum:layerType:clearMask:");
    Ivar iv = class_getInstanceVariable([engine class], "layers");
    NSArray *layers = iv ? [(NSArray *)object_getIvar(engine, iv) copy] : nil;
    NSArray *special = @[@"gifExistsOnLayerNum:", @"drawingExistsOnLayerNum:", @"zapsObjectExistsOnLayerNum:", @"overlayObjectExistsOnLayerNum:", @"particlesExistOnLayerNum:"];
    __block NSUInteger total = 0, empty = 0, d3 = 0, other = 0;
    NSMutableArray *done = [NSMutableArray array], *targets = [NSMutableArray array];
    for (id L in layers) {
        int c = Classify(L); if (c < 0) continue;
        total++;
        unsigned long long ln = (unsigned long long)Num(L, @"layerNum");
        int ty = (int)Num(L, @"layerType");
        Log([NSString stringWithFormat:@"[fill] layer=%llu type=%d class=%d", ln + 1, ty, c]);
        if (ln == srcNum) { [done addObject:@(ln + 1)]; continue; }
        if (gPinSkip && [gPinSkip containsObject:@(ln + 1)]) continue;
        if (c == 0) { empty++; continue; }
        if (c == 1) { d3++; continue; }
        if (c == 2 && (ty == 9 || NDIsSolid(L))) { other++; Log([NSString stringWithFormat:@"[fill] bỏ qua lớp màu %llu", ln + 1]); continue; }
        BOOL sp = (c == 3);
        for (NSString *q in special) if (!sp && EngHas(engine, q, ln)) sp = YES;
        if (sp) { other++; continue; }
        [targets addObject:@[@(ln), @(ty)]];
    }
    NDPace(targets.count, gap, ^(NSUInteger i) {
        unsigned long long ln = [targets[i][0] unsignedLongLongValue]; int ty = [targets[i][1] intValue];
        @try { ((SetupFn)o_setup)(engine, setSel, image, ln, ty, clear); [done addObject:@(ln + 1)]; }
        @catch (NSException *e) { other++; Log([NSString stringWithFormat:@"[fill] layer %llu lỗi: %@", ln, e]); }
    }, ^{
        NDRefreshPreview();
        gTotalReplaced += done.count;
        NSDictionary *r = @{@"done": done, @"total": @(total), @"empty": @(empty), @"d3": @(d3), @"other": @(other), @"ms": @((int)((CFAbsoluteTimeGetCurrent() - t0) * 1000))};
        fin(r);
    });
}
static void FillVideoAsync(id engine, id asset, unsigned long long srcNum, float vol, BOOL multi, double gap, FillDone fin) {
    SEL vs = NSSelectorFromString(@"setupVideoLayer:forLayer:withInitialVolume:multiCheck:");
    Ivar iv = class_getInstanceVariable([engine class], "layers");
    NSArray *layers = iv ? [(NSArray *)object_getIvar(engine, iv) copy] : nil;
    NSMutableArray *done = [NSMutableArray array], *targets = [NSMutableArray array]; __block NSUInteger total = 0;
    for (id L in layers) {
        int c = Classify(L); if (c < 0) continue; total++;
        unsigned long long ln = (unsigned long long)Num(L, @"layerNum");
        Log([NSString stringWithFormat:@"[fill] layer=%llu type=%d class=%d", ln + 1, (int)Num(L, @"layerType"), c]);
        if (ln == srcNum) { [done addObject:@(ln + 1)]; continue; }
        if (gPinSkip && [gPinSkip containsObject:@(ln + 1)]) continue;
        BOOL vidLayer = NO; if (c == 3) { id g = Obj(L, @"imageGenerator"); vidLayer = [Obj(g, @"asset") isKindOfClass:[AVAsset class]]; }
        if (c != 2 && !vidLayer) continue;
        if (c == 2 && ((int)Num(L, @"layerType") == 9 || NDIsSolid(L))) { Log([NSString stringWithFormat:@"[fill] bỏ qua lớp màu %llu", ln + 1]); continue; }
        [targets addObject:@(ln)];
    }
    NDPace(targets.count, gap, ^(NSUInteger i) {
        unsigned long long ln = [targets[i] unsignedLongLongValue];
        @try {
            id useAsset = asset;
            if ([asset isKindOfClass:[AVURLAsset class]]) { NSURL *u = ((AVURLAsset *)asset).URL; if (u) useAsset = [AVURLAsset URLAssetWithURL:u options:nil]; }
            ((VidFn)o_vid)(engine, vs, useAsset, ln, vol, multi); [done addObject:@(ln + 1)];
        }
        @catch (NSException *e) { Log([NSString stringWithFormat:@"[fill] video layer %llu lỗi: %@", ln, e]); }
    }, ^{
        NDRefreshPreview();
        gTotalReplaced += done.count;
        fin(@{@"done": done, @"total": @(total)});
    });
}
static id h_vid(id self, SEL _cmd, id asset, unsigned long long num, float vol, BOOL multi) {
    id ret = ((VidFn)o_vid)(self, _cmd, asset, num, vol, multi);
    if (!gArm || gFilling || !asset) return ret;
    gFilling = YES; gArm = NO; gVidAsset = asset; gVidVol = vol; gVidMulti = multi;
    FillVideoAsync(self, asset, num, vol, multi, StepGap(), ^(NSDictionary *r) {
        gFilling = NO;
        Log([NSString stringWithFormat:@"[fill] video từ bảng app: %@", r]);
        void (^cb)(UIImage *) = gCapCB; gCapCB = nil;
        if (cb) { cb(nil); return; }
        ArmDone(r);
    });
    return ret;
}

#pragma mark - Class scan
static void CollectVCs(UIViewController *vc, NSMutableArray *acc, int d) {
    if (!vc || d > 10 || [acc containsObject:vc]) return;
    [acc addObject:vc];
    CollectVCs(vc.presentedViewController, acc, d + 1);
    for (UIViewController *c in vc.childViewControllers) CollectVCs(c, acc, d + 1);
}
static NSString *ScanClasses(void) {
    NSArray *keys = @[@"Layer", @"Scene", @"Media", @"Import", @"Picker", @"Asset", @"Replace", @"Photo", @"QR", @"Project", @"Split", @"Beat", @"Timeline", @"Review", @"Mixer", @"Select", @"Merge"];
    unsigned cnt = 0;
    const char **names = objc_copyClassNamesForImage([[NSBundle mainBundle] executablePath].UTF8String, &cnt);
    NSMutableString *out = [NSMutableString stringWithFormat:@"# ngduong v6 scan - %u classes\n", cnt];
    for (unsigned i = 0; i < cnt; i++) {
        NSString *n = [NSString stringWithUTF8String:names[i]];
        BOOL hit = NO;
        for (NSString *k in keys) if ([n rangeOfString:k options:NSCaseInsensitiveSearch].location != NSNotFound) { hit = YES; break; }
        if (!hit) continue;
        [out appendFormat:@"\n@%@\n", n];
        Class c = objc_getClass(names[i]);
        unsigned mc = 0; Method *ms = class_copyMethodList(c, &mc);
        for (unsigned j = 0; j < mc; j++)
            [out appendFormat:@"  - %@  [%s]\n", NSStringFromSelector(method_getName(ms[j])), method_getTypeEncoding(ms[j])];
        free(ms);
    }
    // --- classes that implement QRCodeManagerDelegate (nơi app thật sự áp code vào Scene) ---
    Protocol *pr = objc_getProtocol("QRCodeManagerDelegate");
    [out appendString:@"\n# PROTOCOL QRCodeManagerDelegate\n"];
    if (!pr) [out appendString:@"  (không tìm thấy protocol)\n"];
    else {
        for (int req = 1; req >= 0; req--) {
            unsigned pc = 0;
            struct objc_method_description *d = protocol_copyMethodDescriptionList(pr, req, YES, &pc);
            for (unsigned j = 0; j < pc; j++)
                [out appendFormat:@"  %@ %@  [%s]\n", req ? @"required" : @"optional", NSStringFromSelector(d[j].name), d[j].types];
            free(d);
        }
        for (unsigned i = 0; i < cnt; i++) {
            Class c = objc_getClass(names[i]);
            if (!c || !class_conformsToProtocol(c, pr)) continue;
            [out appendFormat:@"\n@DELEGATE %s\n", names[i]];
            unsigned mc = 0; Method *ms = class_copyMethodList(c, &mc);
            for (unsigned j = 0; j < mc; j++)
                [out appendFormat:@"  - %@  [%s]\n", NSStringFromSelector(method_getName(ms[j])), method_getTypeEncoding(ms[j])];
            free(ms);
        }
    }
    free(names);
    // --- các màn hình (VC) đang mở ngay lúc quét: giúp tìm class của màn chỉnh Scene ---
    NSMutableArray *vcs = [NSMutableArray array];
    CollectVCs(KeyWindow().rootViewController, vcs, 0);
    [out appendString:@"\n# VISIBLE VC CHAIN\n"];
    NSMutableSet *seen = [NSMutableSet set];
    for (UIViewController *v in vcs) {
        NSString *cn = NSStringFromClass([v class]);
        [out appendFormat:@"\n@VC %@  (visible=%d)\n", cn, (int)(v.isViewLoaded && v.view.window != nil)];
        if ([seen containsObject:cn] || [cn hasPrefix:@"UI"] || [cn hasPrefix:@"_UI"] || [cn hasPrefix:@"PH"] || [cn hasPrefix:@"NS"]) continue;
        [seen addObject:cn];
        unsigned mc = 0; Method *ms = class_copyMethodList([v class], &mc);
        for (unsigned j = 0; j < mc; j++)
            [out appendFormat:@"  - %@  [%s]\n", NSStringFromSelector(method_getName(ms[j])), method_getTypeEncoding(ms[j])];
        free(ms);
        unsigned ic = 0; Ivar *iv = class_copyIvarList([v class], &ic);
        for (unsigned j = 0; j < ic; j++) [out appendFormat:@"  ivar %s %s\n", ivar_getName(iv[j]), ivar_getTypeEncoding(iv[j])];
        free(iv);
    }
    [out appendFormat:@"\n# log\n%@", gLog ?: @""];
    return out;
}

#pragma mark - UI helpers
#define NDNAME @"VideoStarTool"
static UIColor *Pink(void) { return [UIColor colorWithRed:0.04 green:0.52 blue:1 alpha:1]; }
static UIColor *W(CGFloat a) { return [UIColor colorWithRed:0.04 green:0.52 blue:1 alpha:a]; }
static UIColor *K(CGFloat a) { return [UIColor colorWithRed:1 green:1 blue:1 alpha:a]; }
static UIColor *Plum(void) { return [UIColor colorWithRed:0.04 green:0.52 blue:1 alpha:1]; }
static UIFont *F(CGFloat s, UIFontWeight w) { return [UIFont systemFontOfSize:s weight:w]; }
// Tiếng giọt nước: tự tổng hợp (bloop + gợn vang lại), phát bằng System Sound
static UIView *gProg; static BOOL gKeepAwake = NO, gHaptic = YES; static BOOL gSoundOn = YES, gHideFab = NO, gTempHide = NO; static UIButton *gSndBtn, *gFabBtn;
static void SettingsLoad(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if ([d objectForKey:@"ngduong.sound"]) gSoundOn = [d boolForKey:@"ngduong.sound"];
    gHideFab = NO;
    gKeepAwake = [d boolForKey:@"ngduong.awake"]; if ([d objectForKey:@"ngduong.haptic"]) gHaptic = [d boolForKey:@"ngduong.haptic"];
    [UIApplication sharedApplication].idleTimerDisabled = gKeepAwake;
}
static void SettingsSave(void) { NSUserDefaults *d = [NSUserDefaults standardUserDefaults]; [d setBool:gSoundOn forKey:@"ngduong.sound"]; [d setBool:gHideFab forKey:@"ngduong.hidefab2"]; [d setBool:gKeepAwake forKey:@"ngduong.awake"]; [d setBool:gHaptic forKey:@"ngduong.haptic"]; }
static SystemSoundID gSq[3]; static BOOL gSqInit; static int gSqN;
static void SqInit(void) {
    if (gSqInit) return; gSqInit = YES;
    const double sr = 22050; double base[3] = {196.0, 233.1, 261.6}, dur[3] = {0.26, 0.26, 0.30}; // trầm: G3 / Bb3 / C4
    for (int v = 0; v < 3; v++) {
        int n = (int)(sr * dur[v]); NSMutableData *pcm = [NSMutableData dataWithLength:n * 2]; int16_t *o = pcm.mutableBytes;
        for (int i = 0; i < n; i++) {
            double tt = i / sr, f = base[v] * (1 + 0.05 * exp(-tt * 40));
            double a = (1 - exp(-tt * 220)) * exp(-tt * 13); // vào nhẹ, tắt mượt, không gắt
            double x = (sin(2 * M_PI * f * tt) * 0.9 + sin(2 * M_PI * f * 2 * tt) * 0.09 * exp(-tt * 30)) * a;
            o[i] = (int16_t)(x * 0.5 * 32767);
        }
        NSMutableData *w = [NSMutableData data]; uint32_t dl = (uint32_t)pcm.length, rl = 36 + dl, sr32 = (uint32_t)sr, br = sr32 * 2; uint16_t fm = 1, ch = 1, ba = 2, bp = 16; uint32_t sixteen = 16;
        [w appendBytes:"RIFF" length:4]; [w appendBytes:&rl length:4]; [w appendBytes:"WAVEfmt " length:8]; [w appendBytes:&sixteen length:4];
        [w appendBytes:&fm length:2]; [w appendBytes:&ch length:2]; [w appendBytes:&sr32 length:4]; [w appendBytes:&br length:4]; [w appendBytes:&ba length:2]; [w appendBytes:&bp length:2];
        [w appendBytes:"data" length:4]; [w appendBytes:&dl length:4]; [w appendData:pcm];
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"nddrop%d.wav", v]];
        [w writeToFile:path atomically:YES];
        AudioServicesCreateSystemSoundID((__bridge CFURLRef)[NSURL fileURLWithPath:path], &gSq[v]);
    }
}
static SystemSoundID gClkSID;
static NSString *NDClickPath(void) { NSString *d = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject; return [d stringByAppendingPathComponent:@"ngduong_click.m4a"]; }
static void NDClickReset(void) { if (gClkSID) { AudioServicesDisposeSystemSoundID(gClkSID); gClkSID = 0; } }
// mode: 0 tắt, 1 âm hệ thống, 2 file của bạn. Chưa chọn = giữ kiểu cũ
static BOOL NDClick(void) {
    id mv = [[NSUserDefaults standardUserDefaults] objectForKey:@"nd.snd.mode"]; if (!mv) return NO;
    NSInteger m = [mv integerValue];
    if (m == 0) return YES;
    if (m == 1) { AudioServicesPlaySystemSound(1104); return YES; }
    if (!gClkSID) { NSURL *u = [NSURL fileURLWithPath:NDClickPath()]; if ([[NSFileManager defaultManager] fileExistsAtPath:u.path]) AudioServicesCreateSystemSoundID((__bridge CFURLRef)u, &gClkSID); }
    AudioServicesPlaySystemSound(gClkSID ? gClkSID : 1104); return YES;
}
static void Squeak(void) { if (NDClick()) return; if (!gSoundOn) return; SqInit(); static const int seq[4] = {0, 1, 2, 1}; int v = seq[gSqN++ % 4]; if (gSq[v]) AudioServicesPlaySystemSound(gSq[v]); }
static void Glow(CALayer *l, CGFloat r, CGFloat o) {
    l.shadowColor = UIColor.blackColor.CGColor; l.shadowRadius = r; l.shadowOpacity = o * 0.22; l.shadowOffset = CGSizeMake(0, r * 0.25);
}
// Giao diện kính: chữ trắng, nền trong suốt. Không dùng icon nữa (Sym trả về nil).
static UIColor *GI(void) { return [UIColor colorWithWhite:1 alpha:0.96]; }
static UIColor *GInk(void) { return [UIColor colorWithRed:0.07 green:0.07 blue:0.09 alpha:1]; }
static UIColor *GW(CGFloat a) { return [UIColor colorWithWhite:1 alpha:a]; }
static UIColor *GK(CGFloat a) { return [UIColor colorWithRed:0.05 green:0.05 blue:0.07 alpha:a]; }
static UIImage *Sym(NSString *n, CGFloat sz) { return nil; }
static UILabel *Lbl(NSString *t, UIFont *f, UIColor *c, CGRect r) {
    UILabel *l = [[UILabel alloc] initWithFrame:r];
    l.text = t; l.font = f; l.textColor = c; return l;
}
// Viền sáng chạy dọc mép (conic gradient, điểm sáng chạy vòng quanh)
static UIColor *gRimCol;
#define RC(a) ((id)[(gRimCol ?: [UIColor whiteColor]) colorWithAlphaComponent:(a)].CGColor)
static void RunRim(CALayer *host, CGRect r, CGFloat rad, CGFloat lw, CFTimeInterval dur, CGFloat peak) {
    CAGradientLayer *g = [CAGradientLayer layer]; g.frame = r; g.type = kCAGradientLayerConic;
    g.startPoint = CGPointMake(0.5, 0.5); g.endPoint = CGPointMake(0.5, 0);
    g.colors = @[RC(0), RC(0), RC(peak), RC(0)];
    g.locations = @[@0, @0.6, @0.9, @1];
    CAShapeLayer *m = [CAShapeLayer layer]; m.frame = g.bounds; m.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(g.bounds, lw / 2, lw / 2) cornerRadius:MAX(rad - lw / 2, 0)].CGPath;
    m.fillColor = nil; m.strokeColor = UIColor.blackColor.CGColor; m.lineWidth = lw; g.mask = m;
    CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"endPoint"];
    a.values = @[[NSValue valueWithCGPoint:CGPointMake(0.5, 0)], [NSValue valueWithCGPoint:CGPointMake(1, 0)], [NSValue valueWithCGPoint:CGPointMake(1, 0.5)], [NSValue valueWithCGPoint:CGPointMake(1, 1)], [NSValue valueWithCGPoint:CGPointMake(0.5, 1)], [NSValue valueWithCGPoint:CGPointMake(0, 1)], [NSValue valueWithCGPoint:CGPointMake(0, 0.5)], [NSValue valueWithCGPoint:CGPointMake(0, 0)], [NSValue valueWithCGPoint:CGPointMake(0.5, 0)]];
    a.duration = dur; a.repeatCount = HUGE_VALF; [g addAnimation:a forKey:@"run"];
    [host addSublayer:g];
}
// Nhật ký dạng kính
static void ShowLogGlass(void) {
    UIWindow *w = KeyWindow(); if (!w) return;
    UIView *dim = [[UIView alloc] initWithFrame:w.bounds]; dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35]; dim.alpha = 0;
    CGFloat cw = MIN(w.bounds.size.width - 32, 420), ch = MIN(w.bounds.size.height - 160, 560);
    UIView *c = [[UIView alloc] initWithFrame:CGRectMake((w.bounds.size.width - cw) / 2, (w.bounds.size.height - ch) / 2, cw, ch)]; c.layer.cornerRadius = 28;
    UIVisualEffectView *ef = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]]; ef.frame = c.bounds; ef.layer.cornerRadius = 28; ef.clipsToBounds = YES; ef.alpha = 0.85; [c addSubview:ef];
    c.layer.borderWidth = 0.6; c.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.16].CGColor;
    [c addSubview:Lbl(@"Nhật ký VideoStarTool", F(18, UIFontWeightHeavy), GI(), CGRectMake(20, 16, cw - 40, 24))];
    UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(14, 48, cw - 28, ch - 48 - 64)]; tv.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05]; tv.layer.cornerRadius = 16; tv.editable = NO;
    tv.textColor = [UIColor colorWithWhite:1 alpha:0.82]; tv.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular]; tv.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    NSString *txt = gLog.length ? gLog : @"(trống)"; if (txt.length > 9000) txt = [txt substringFromIndex:txt.length - 9000];
    NSString *prev = [NSString stringWithContentsOfFile:NDDocFile(@"ngduong_prev.txt") encoding:NSUTF8StringEncoding error:nil];
    if (prev.length) { if (prev.length > 3500) prev = [prev substringFromIndex:prev.length - 3500]; txt = [NSString stringWithFormat:@"=== LẦN CHẠY TRƯỚC (cuối) ===\n%@\n=== LẦN NÀY ===\n%@", prev, txt]; }
    tv.text = txt; [c addSubview:tv];
    void (^close)(void) = ^{ [UIView animateWithDuration:0.2 animations:^{ dim.alpha = 0; } completion:^(BOOL f) { [dim removeFromSuperview]; }]; };
    UIButton *cp = [UIButton buttonWithType:UIButtonTypeSystem]; cp.frame = CGRectMake(14, ch - 54, (cw - 38) / 2, 40); cp.layer.cornerRadius = 20; cp.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08]; cp.layer.borderWidth = 0.6; cp.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.2].CGColor;
    [cp setTitle:@"Chép" forState:UIControlStateNormal]; [cp setTitleColor:GI() forState:UIControlStateNormal]; cp.titleLabel.font = F(14, UIFontWeightBold);
    NDAdd(cp, ^(UIAction *a) { UIPasteboard.generalPasteboard.string = tv.text ?: @""; [cp setTitle:@"Đã chép" forState:UIControlStateNormal]; });
    UIButton *cl = [UIButton buttonWithType:UIButtonTypeSystem]; cl.frame = CGRectMake(24 + (cw - 38) / 2, ch - 54, (cw - 38) / 2, 40); cl.layer.cornerRadius = 20; cl.backgroundColor = [UIColor colorWithWhite:1 alpha:0.18];
    [cl setTitle:@"Đóng" forState:UIControlStateNormal]; [cl setTitleColor:GI() forState:UIControlStateNormal]; cl.titleLabel.font = F(14, UIFontWeightHeavy);
    NDAdd(cl, ^(UIAction *a) { close(); });
    [c addSubview:cp]; [c addSubview:cl]; [dim addSubview:c]; [w addSubview:dim];
    [UIView animateWithDuration:0.25 animations:^{ dim.alpha = 1; } completion:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ if (tv.text.length) [tv scrollRangeToVisible:NSMakeRange(tv.text.length - 1, 1)]; });
}
static void Tap(void) { [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred]; Squeak(); }

static void BulkBegin(void);
static CALayer *AddHeartLayer(CALayer *parent, CGSize sz);
static CALayer *AddCosmos(CALayer *parent, CGSize sz);
static UIView *StarView(CGFloat size, UIColor *fill);
static void Ripple(UIView *host, CGPoint at);
static void RepeatPicked(NSArray *imgs); static void ChainPicked(NSArray *imgs);
static void ReplacePicked(NSArray *imgs); static void SinglePicked(NSArray *imgs); static void AlertWatch(BOOL on);
static void PresentPicker(NSInteger limit, int mode, BOOL ordered);
static UIViewController *FindWiz(void);
static void BulkPrepare(NSArray *imgs);
static void StartReplace(void);
static void ScanBegin(void);
static void LibOpen(void); static void LibSingleSet(NSMutableDictionary *set);
static void LibSingleOpen(void);
static void LibOpenKind(int k);
static void LibPinPicked(NSArray *imgs);
static void LibPicked(NSArray *imgs);
static void ScanHistory(NSArray *imgs);
static void BulkRun(NSArray *imgs, NSArray *codes, NSArray *media);
static void MediaPicked(NSArray *media);
static int gPickMode = 0; // 0 = nhập QR hàng loạt, 1 = dò ảnh QR, 2 = ảnh thay media tự động, 3 = Thay Media, 4 = 1 code nhiều lần

static void QuickPill(NSString *msg);
static UIView *NDMascot(CGFloat S);
static UIImage *NDMascotImage(CGFloat S) {
    UIView *m = NDMascot(S);
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat];
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S) format:fm] imageWithActions:^(UIGraphicsImageRendererContext *c) { [m.layer renderInContext:c.CGContext]; }];
}
// gắn nhân vật đại diện lên đầu mọi hộp thoại hệ thống
static void NDDeco(UIAlertController *ac) {
    @try {
        NSTextAttachment *at = [NSTextAttachment new]; at.image = NDMascotImage(44); at.bounds = CGRectMake(0, -6, 44, 44);
        NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.alignment = NSTextAlignmentCenter; ps.paragraphSpacing = 4; ps.lineSpacing = 4;
        NSMutableAttributedString *as = [[NSMutableAttributedString alloc] initWithString:@"\n" attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:10]}];
        [as appendAttributedString:[NSAttributedString attributedStringWithAttachment:at]];
        [as appendAttributedString:[[NSAttributedString alloc] initWithString:ac.title.length ? [@"\n" stringByAppendingString:ac.title] : @"" attributes:@{NSFontAttributeName: F(17, UIFontWeightHeavy), NSForegroundColorAttributeName: [UIColor colorWithRed:1 green:0.80 blue:0.90 alpha:1]}]];
        [as addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, as.length)];
        [ac setValue:as forKey:@"attributedTitle"];
    } @catch (NSException *e) {}
}
static void QuickPill(NSString *msg) {
    UIWindow *w = KeyWindow(); if (!w || !msg.length) return;
    CGFloat maxW = w.bounds.size.width - 32, pad = 14;
    UILabel *lb = Lbl(msg, [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold], UIColor.whiteColor, CGRectZero); lb.numberOfLines = 3; lb.textAlignment = NSTextAlignmentCenter;
    CGSize ts = [lb sizeThatFits:CGSizeMake(maxW - pad * 2, 200)];
    CGFloat h = ts.height + 20, wd = MIN(maxW, ts.width + pad * 2);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake((w.bounds.size.width - wd) / 2, w.safeAreaInsets.top + 10, wd, h)];
    card.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.92]; card.layer.cornerRadius = MIN(18, h / 2); card.userInteractionEnabled = NO;
    lb.frame = CGRectMake(pad, 10, ts.width + 1, ts.height); [card addSubview:lb];
    card.alpha = 0; [w addSubview:card];
    double hold = 1.5 + MIN(2.0, msg.length * 0.025);
    [UIView animateWithDuration:0.2 animations:^{ card.alpha = 1; } completion:^(BOOL f) {
        [UIView animateWithDuration:0.25 delay:hold options:0 animations:^{ card.alpha = 0; } completion:^(BOOL f2) { [card removeFromSuperview]; }];
    }];
}
static void QuickToast(NSString *msg) { }   // đã tắt toàn bộ thông báo
static void NDSheetFromAlert(UIAlertController *ac);
static void NDShowAlertTry(UIAlertController *ac, int n) {
    UIViewController *t = TopVC();
    BOOL busy = !t || t.isBeingDismissed || t.isBeingPresented || t.presentedViewController || [t isKindOfClass:NSClassFromString(@"PHPickerViewController")];
    if (busy && n < 50) { After(0.1, ^{ NDShowAlertTry(ac, n + 1); }); return; }   // bộ chọn ảnh còn đang đóng -> chờ rồi mới hiện
    NDSheetFromAlert(ac);
}
static void NDShowAlert(UIAlertController *ac) {
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    NDShowAlertTry(ac, 0);
}
static NSArray *gSceneList;   // các Scene (0-based) người dùng tự đánh dấu; nil = dùng khoảng Đầu/Cuối của app
static void ConfirmPopup(NSString *title, NSString *msg, NSString *okTitle, void (^onOK)(void)) {
    if (![title hasPrefix:@"Xóa"]) { if (onOK) After(0.05, onOK); return; }   // không hỏi xác nhận, chỉ hỏi khi xóa dữ liệu
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { gSceneList = nil; }]];
    [ac addAction:[UIAlertAction actionWithTitle:okTitle ?: @"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { if (onOK) After(0.25, onOK); }]];
    NDShowAlert(ac);
}
static NSArray *ParseScenes(NSString *t) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *tok in [t componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@", ;"]]) {
        if (!tok.length) continue;
        NSArray *p = [tok componentsSeparatedByString:@"-"]; NSInteger a = [p[0] integerValue], b = p.count > 1 ? [p[1] integerValue] : a;
        if (a < 1 || b < a || b - a > 400) continue;
        for (NSInteger k = a; k <= b && out.count < 400; k++) if (![out containsObject:@(k - 1)]) [out addObject:@(k - 1)];
    }
    return out;
}
// Hỏi Scene cần nhập (vd 1,3,5-8). Để trống = theo Cài đặt Đầu / Cài đặt Cuối của Video Star
static void ScenePrompt(NSString *title, NSString *msg, NSString *okTitle, void (^onOK)(void)) {
    gSceneList = nil; if (onOK) After(0.05, onOK); return;   // bỏ hộp hỏi Scene, theo Cài đặt Đầu/Cuối
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:[msg stringByAppendingString:@"\n\nĐánh dấu Scene cần nhập, ví dụ: 1, 3, 5-8. Để trống = theo Cài đặt Đầu/Cuối."] preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"Scene: 1, 3, 5-8"; tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation; }];
    __weak UIAlertController *wac = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:okTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSArray *l = ParseScenes(wac.textFields.firstObject.text ?: @""); gSceneList = l.count ? l : nil; onOK();
    }]];
    NDShowAlert(ac);
}


static void ChoicePopup(NSString *title, NSString *msg, NSArray *labels, void (^pick)(NSInteger)) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    for (NSUInteger i = 0; i < labels.count; i++) {
        NSInteger idx = (NSInteger)i;
        [ac addAction:[UIAlertAction actionWithTitle:labels[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { if (pick) After(0.25, ^{ pick(idx); }); }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    NDShowAlert(ac);
}

static void ShowQRPreview(NSDictionary *e) {
    UIWindow *w = KeyWindow(); if (!w || ![e isKindOfClass:[NSDictionary class]]) return;
    NSString *code = e[@"code"];
    UIImage *img = [UIImage imageWithContentsOfFile:ImgPath(code)];
    UIView *dim = [[UIView alloc] initWithFrame:w.bounds]; dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.4]; dim.alpha = 0;
    CGFloat top = w.safeAreaInsets.top + 20, bot = w.safeAreaInsets.bottom + 20, W2 = w.bounds.size.width;
    UILabel *t = Lbl(@"Ảnh QR đã nhập", F(20, UIFontWeightHeavy), GI(), CGRectMake(20, top, W2 - 40, 28)); t.textAlignment = NSTextAlignmentCenter; [dim addSubview:t];
    CGFloat ih = w.bounds.size.height - top - bot - 28 - 150;
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(24, top + 40, W2 - 48, ih)];
    box.backgroundColor = GI(); box.layer.cornerRadius = 20; box.clipsToBounds = YES; [dim addSubview:box];
    if (img) {
        UIImageView *iv = [[UIImageView alloc] initWithImage:img]; iv.contentMode = UIViewContentModeScaleAspectFit; iv.frame = CGRectInset(box.bounds, 8, 8); [box addSubview:iv];
    } else {
        UILabel *n = Lbl(@"Không có ảnh lưu cho code này\n(nhập trước khi có tính năng lưu ảnh)", F(14, UIFontWeightMedium), GInk(), box.bounds);
        n.numberOfLines = 0; n.textAlignment = NSTextAlignmentCenter; [box addSubview:n];
    }
    UILabel *cl = Lbl(code, [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightBold], GI(), CGRectMake(24, top + 48 + ih, W2 - 48, 22));
    cl.textAlignment = NSTextAlignmentCenter; cl.adjustsFontSizeToFitWidth = YES; cl.minimumScaleFactor = 0.6; [dim addSubview:cl];
    void (^close)(void) = ^{ [UIView animateWithDuration:0.2 animations:^{ dim.alpha = 0; } completion:^(BOOL f) { [dim removeFromSuperview]; }]; };
    CGFloat by = w.bounds.size.height - bot - 96, bw = (W2 - 48 - 10) / 2;
    UIButton *b1 = [UIButton buttonWithType:UIButtonTypeSystem]; b1.frame = CGRectMake(24, by, bw, 44); b1.layer.cornerRadius = 22; b1.backgroundColor = GW(0.1);
    [b1 setTitle:@"Sao chép code" forState:UIControlStateNormal]; [b1 setTitleColor:GI() forState:UIControlStateNormal]; b1.titleLabel.font = F(14.5, UIFontWeightBold);
    NDAdd(b1, ^(UIAction *a) { UIPasteboard.generalPasteboard.string = code; [b1 setTitle:@"Đã sao chép" forState:UIControlStateNormal]; });
    UIButton *b2 = [UIButton buttonWithType:UIButtonTypeSystem]; b2.frame = CGRectMake(24 + bw + 10, by, bw, 44); b2.layer.cornerRadius = 22; b2.backgroundColor = GW(0.1);
    [b2 setTitle:@"Chia sẻ / Lưu ảnh" forState:UIControlStateNormal]; [b2 setTitleColor:GI() forState:UIControlStateNormal]; b2.titleLabel.font = F(14.5, UIFontWeightBold);
    b2.enabled = img != nil; b2.alpha = img ? 1 : 0.4;
    NDAdd(b2, ^(UIAction *a) {
        UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[img] applicationActivities:nil];
        av.popoverPresentationController.sourceView = b2; [TopVC() presentViewController:av animated:YES completion:nil];
    });
    UIButton *b3 = [UIButton buttonWithType:UIButtonTypeSystem]; b3.frame = CGRectMake(24, by + 52, W2 - 48, 44); b3.layer.cornerRadius = 22; b3.backgroundColor = GI();
    [b3 setTitle:@"Đóng" forState:UIControlStateNormal]; [b3 setTitleColor:GInk() forState:UIControlStateNormal]; b3.titleLabel.font = F(15, UIFontWeightHeavy);
    NDAdd(b3, ^(UIAction *a) { close(); });
    [dim addSubview:b1]; [dim addSubview:b2]; [dim addSubview:b3]; [w addSubview:dim];
    [UIView animateWithDuration:0.25 animations:^{ dim.alpha = 1; }];
}

#pragma mark - UI
static UIImage *PetalImage(CGFloat gray, int variant);
static CALayer *AddPetalLayer(CALayer *parent, CGSize sz, int count, CGFloat minW, CGFloat maxW, CGFloat opMul);

static UIView *gIntro, *gCover; // khai báo trước (định nghĩa tạm), dùng trong NDUI
static UILabel *gFpsLbl;
static UIImage *PolkaImage(void) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(30, 30) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGContextSetFillColorWithColor(c.CGContext, [UIColor colorWithRed:1 green:0.62 blue:0.80 alpha:0.16].CGColor);
        CGContextFillEllipseInRect(c.CGContext, CGRectMake(5, 5, 5, 5)); CGContextFillEllipseInRect(c.CGContext, CGRectMake(20, 20, 5, 5));
    }];
}
// Nhân vật chibi (tự vẽ, nhân vật riêng của tool): thân tròn trắng, tai, má hồng, mắt chớp, ngôi sao xoay trên đầu
static UIView *MascotView(CGFloat s) {
    // Nhân vật riêng của Painuzz: bé tóc đen mái dài, mắt tròn to, khăn đỏ (tự vẽ bằng code)
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, s, s)];
    UIColor *ink = [UIColor colorWithRed:0.05 green:0.05 blue:0.06 alpha:1];
    UIColor *red = [UIColor colorWithRed:0.90 green:0.18 blue:0.15 alpha:1];
    CALayer *host = [CALayer layer]; host.frame = v.bounds; [v.layer addSublayer:host];
    CAShapeLayer *(^shape)(UIBezierPath *, UIColor *, UIColor *, CGFloat) = ^CAShapeLayer *(UIBezierPath *pp, UIColor *fill, UIColor *stroke, CGFloat lw) {
        CAShapeLayer *l = [CAShapeLayer layer]; l.path = pp.CGPath; l.fillColor = fill ? fill.CGColor : nil; l.strokeColor = stroke ? stroke.CGColor : nil; l.lineWidth = lw; l.lineJoin = kCALineJoinRound; l.lineCap = kCALineCapRound; [host addSublayer:l]; return l;
    };
    CGFloat lw = MAX(1.2, s * 0.018);
    // thân áo đen
    UIBezierPath *bd = [UIBezierPath bezierPath]; [bd moveToPoint:CGPointMake(s * 0.30, s * 0.82)]; [bd addLineToPoint:CGPointMake(s * 0.70, s * 0.82)]; [bd addLineToPoint:CGPointMake(s * 0.78, s * 1.0)]; [bd addLineToPoint:CGPointMake(s * 0.22, s * 1.0)]; [bd closePath];
    shape(bd, ink, nil, 0);
    // tóc sau (khối đen tròn + hai lọn buông)
    UIBezierPath *hr = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(s * 0.12, s * 0.06, s * 0.76, s * 0.70)];
    for (int k = 0; k < 2; k++) {
        CGFloat x0 = k ? 0.88 : 0.12, dir = k ? -1 : 1;
        [hr moveToPoint:CGPointMake(s * x0, s * 0.45)]; [hr addLineToPoint:CGPointMake(s * (x0 + dir * 0.14), s * 0.90)]; [hr addLineToPoint:CGPointMake(s * (x0 + dir * 0.08), s * 0.40)]; [hr closePath];
    }
    shape(hr, ink, nil, 0);
    // mặt trắng
    shape([UIBezierPath bezierPathWithOvalInRect:CGRectMake(s * 0.25, s * 0.34, s * 0.50, s * 0.42)], UIColor.whiteColor, nil, 0);
    // mái đen chữ V
    UIBezierPath *fr = [UIBezierPath bezierPath]; [fr moveToPoint:CGPointMake(s * 0.18, s * 0.20)];
    [fr addCurveToPoint:CGPointMake(s * 0.50, s * 0.56) controlPoint1:CGPointMake(s * 0.28, s * 0.34) controlPoint2:CGPointMake(s * 0.42, s * 0.50)];
    [fr addCurveToPoint:CGPointMake(s * 0.82, s * 0.20) controlPoint1:CGPointMake(s * 0.58, s * 0.50) controlPoint2:CGPointMake(s * 0.74, s * 0.34)];
    [fr addLineToPoint:CGPointMake(s * 0.82, s * 0.10)]; [fr addLineToPoint:CGPointMake(s * 0.18, s * 0.10)]; [fr closePath];
    shape(fr, ink, nil, 0);
    // mắt to có chớp
    for (int k = 0; k < 2; k++) {
        CGFloat ex = s * (k ? 0.54 : 0.26), ey = s * 0.44, ed = s * 0.21;
        UIBezierPath *ep = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(ex, ey, ed, ed)];
        CALayer *eg = [CALayer layer]; eg.bounds = CGRectMake(0, 0, s, s); eg.anchorPoint = CGPointMake(0.5, (ey + ed / 2) / s); eg.position = CGPointMake(s / 2, ey + ed / 2); [host addSublayer:eg];
        CAShapeLayer *ring = [CAShapeLayer layer]; ring.path = ep.CGPath; ring.fillColor = UIColor.whiteColor.CGColor; ring.strokeColor = [UIColor colorWithWhite:0.2 alpha:1].CGColor; ring.lineWidth = lw; [eg addSublayer:ring];
        CAShapeLayer *pu = [CAShapeLayer layer]; pu.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(ex + ed * (k ? 0.12 : 0.30), ey + ed * 0.10, ed * 0.58, ed * 0.80)].CGPath; pu.fillColor = ink.CGColor; [eg addSublayer:pu];
        CAKeyframeAnimation *bk = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale.y"]; bk.values = @[@1, @1, @0.08, @1, @1]; bk.keyTimes = @[@0, @0.9, @0.935, @0.97, @1]; bk.duration = 3.8; bk.repeatCount = HUGE_VALF; [eg addAnimation:bk forKey:@"blink"];
    }
    // miệng nhỏ
    shape([UIBezierPath bezierPathWithOvalInRect:CGRectMake(s * 0.465, s * 0.665, s * 0.07, s * 0.05)], ink, nil, 0);
    // khăn đỏ
    UIBezierPath *sc = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(s * 0.28, s * 0.725, s * 0.44, s * 0.11) cornerRadius:s * 0.05];
    [sc moveToPoint:CGPointMake(s * 0.30, s * 0.77)]; [sc addLineToPoint:CGPointMake(s * 0.70, s * 0.80)];
    CAShapeLayer *scl = shape(sc, red, nil, 0); (void)scl;
    CABasicAnimation *bob = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; bob.fromValue = @0; bob.toValue = @(-s * 0.03); bob.duration = 1.0; bob.autoreverses = YES; bob.repeatCount = HUGE_VALF; bob.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [host addAnimation:bob forKey:@"bob"];
    return v;
}
static UIFont *Serif(CGFloat sz) { UIFont *f = [UIFont fontWithName:@"Didot-Italic" size:sz] ?: [UIFont fontWithName:@"Georgia-Italic" size:sz]; return f ?: [UIFont italicSystemFontOfSize:sz]; }
static UIFont *Mono(CGFloat sz, UIFontWeight w) { return [UIFont monospacedSystemFontOfSize:sz weight:w]; }
// hạt nhiễu phim (grain) để nền có cảm giác ảnh đen trắng cũ
static UIImage *GrainImage(void) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 1; f.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(96, 96) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        for (int i = 0; i < 2600; i++) { CGContextSetGrayFillColor(c.CGContext, (arc4random() & 1) ? 1 : 0, 0.55); CGContextFillRect(c.CGContext, CGRectMake(arc4random_uniform(96), arc4random_uniform(96), 1, 1)); }
    }];
}
static void AddBracket(CALayer *host, CGPoint at, int sx, int sy) {
    CAShapeLayer *l = [CAShapeLayer layer]; UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(at.x + sx * 16, at.y)]; [p addLineToPoint:at]; [p addLineToPoint:CGPointMake(at.x, at.y + sy * 16)];
    l.path = p.CGPath; l.strokeColor = W(0.75).CGColor; l.fillColor = nil; l.lineWidth = 1.3; [host addSublayer:l];
}
static CALayer *gCosHost; static CMMotionManager *gMM;
static void StartParallax(void) {
    if (!gCosHost) return;
    if (!gMM) gMM = [CMMotionManager new];
    if (!gMM.deviceMotionAvailable || gMM.deviceMotionActive) return;
    gMM.deviceMotionUpdateInterval = 1.0 / 30;
    [gMM startDeviceMotionUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMDeviceMotion *m, NSError *e) {
        if (!m || !gCosHost) return;
        double dx = MAX(-1.0, MIN(1.0, m.attitude.roll)) * -20, dy = MAX(-1.0, MIN(1.0, m.attitude.pitch - 0.9)) * 20;
        [CATransaction begin]; [CATransaction setDisableActions:YES]; gCosHost.transform = CATransform3DMakeTranslation(dx, dy, 0); [CATransaction commit];
    }];
}
static void StopParallax(void) { [gMM stopDeviceMotionUpdates]; gCosHost.transform = CATransform3DIdentity; }
@interface NDPass : UIView @end
@implementation NDPass
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { UIView *h = [super hitTest:p withEvent:e]; return h == self ? nil : h; }
@end
static CGPoint gSheetOrigin; static BOOL gSheetPlaced; static UIPanGestureRecognizer *gSheetPan;
@interface NDUI : NSObject <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *overlay, *dim, *sheet, *featuresView, *infoView, *seg, *segThumb, *fab;
@property (nonatomic, strong) UIButton *tabA, *tabB, *tabC;
@property (nonatomic, strong) UIView *historyView;
@property (nonatomic, strong) UITextField *histSearch;
@property (nonatomic, strong) UITableView *histTable;
@property (nonatomic, strong) UILabel *histCount;
@property (nonatomic, strong) NSArray *histData;
@property (nonatomic, strong) UILabel *hookLbl, *countLbl;
@property (nonatomic, assign) CGFloat H, W;
+ (instancetype)shared;
- (void)openSheet;
- (void)installIn:(UIWindow *)w;
@end

@interface NDPickQR : NSObject <PHPickerViewControllerDelegate> @end
static NDPickQR *gPickQR;
@implementation NDPickQR
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!results.count) { if (gPickMode == 2) { Log(@"[bulk] không chọn ảnh thay, nhập QR không thay ảnh"); After(0.4, ^{ BulkRun(gPendImgs, gPendCodes, nil); }); } return; }
    NSMutableArray *datas = [NSMutableArray array];
    for (NSUInteger i = 0; i < results.count; i++) [datas addObject:[NSNull null]];
    dispatch_group_t g = dispatch_group_create();
    for (NSUInteger i = 0; i < results.count; i++) {
        dispatch_group_enter(g);
        [results[i].itemProvider loadDataRepresentationForTypeIdentifier:@"public.image" completionHandler:^(NSData *d, NSError *e) {
            if (d) @synchronized (datas) { datas[i] = d; }
            dispatch_group_leave(g);
        }];
    }
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{
        NSMutableArray *out = [NSMutableArray array];
        for (id d in datas) if ([d isKindOfClass:[NSData class]]) [out addObject:d];
        Log([NSString stringWithFormat:@"[bulk] đã chọn %lu ảnh, đọc được %lu", (unsigned long)results.count, (unsigned long)out.count]);
        if (gPickMode == 1) ScanHistory(out); else if (gPickMode == 2) MediaPicked(out); else if (gPickMode == 3) ReplacePicked(out); else if (gPickMode == 4) RepeatPicked(out); else if (gPickMode == 5) ChainPicked(out); else if (gPickMode == 7) LibPicked(out); else if (gPickMode == 8) LibPinPicked(out); else if (gPickMode == 6) SinglePicked(out); else BulkPrepare(out);
    });
}
@end


#pragma mark - Nút gắn thẳng vào màn hình Multi-layer của app

#pragma mark - Giao diện kawaii (nền màu nước hồng, hoa anh đào, sao, tim, nơ) + nhân vật riêng + intro
static UIBezierPath *NDHeartPath(CGFloat w, CGFloat h);
static void NDDrawGlyph(int kind, CGPoint c, CGFloat r, CGFloat rot, UIColor *col) {
    CGContextRef g = UIGraphicsGetCurrentContext(); if (!g) return;
    CGContextSaveGState(g); CGContextTranslateCTM(g, c.x, c.y); CGContextRotateCTM(g, rot); [col setFill];
    switch (kind) {
        case 0: {   // hoa 5 cánh
            for (int i = 0; i < 5; i++) { CGContextSaveGState(g); CGContextRotateCTM(g, i * 2 * M_PI / 5); [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-r * 0.34, -r, r * 0.68, r * 0.95)] fill]; CGContextRestoreGState(g); }
            [[UIColor colorWithWhite:1 alpha:0.75] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-r * 0.14, -r * 0.14, r * 0.28, r * 0.28)] fill]; break; }
        case 1: {   // sao 5 cánh
            UIBezierPath *p = [UIBezierPath bezierPath];
            for (int i = 0; i < 10; i++) { double a = -M_PI / 2 + i * M_PI / 5, rr = (i % 2) ? r * 0.48 : r; CGPoint q = CGPointMake(cos(a) * rr, sin(a) * rr); if (!i) [p moveToPoint:q]; else [p addLineToPoint:q]; }
            [p closePath]; p.lineJoinStyle = kCGLineJoinRound; p.lineWidth = r * 0.18; [col setStroke]; [p stroke]; [p fill]; break; }
        case 2: {   // lấp lánh 4 cánh
            UIBezierPath *p = [UIBezierPath bezierPath]; CGFloat k = r * 0.14;
            [p moveToPoint:CGPointMake(0, -r)]; [p addQuadCurveToPoint:CGPointMake(r, 0) controlPoint:CGPointMake(k, -k)]; [p addQuadCurveToPoint:CGPointMake(0, r) controlPoint:CGPointMake(k, k)];
            [p addQuadCurveToPoint:CGPointMake(-r, 0) controlPoint:CGPointMake(-k, k)]; [p addQuadCurveToPoint:CGPointMake(0, -r) controlPoint:CGPointMake(-k, -k)]; [p fill]; break; }
        case 3: {   // tim
            CGContextTranslateCTM(g, -r, -r * 0.9); [NDHeartPath(2 * r, 1.8 * r) fill]; break; }
        default: {  // nơ
            UIBezierPath *l = [UIBezierPath bezierPath]; [l moveToPoint:CGPointZero]; [l addQuadCurveToPoint:CGPointMake(-r, -r * 0.55) controlPoint:CGPointMake(-r * 0.5, -r * 0.7)]; [l addLineToPoint:CGPointMake(-r, r * 0.55)]; [l addQuadCurveToPoint:CGPointZero controlPoint:CGPointMake(-r * 0.5, r * 0.7)];
            UIBezierPath *rr2 = [UIBezierPath bezierPath]; [rr2 moveToPoint:CGPointZero]; [rr2 addQuadCurveToPoint:CGPointMake(r, -r * 0.55) controlPoint:CGPointMake(r * 0.5, -r * 0.7)]; [rr2 addLineToPoint:CGPointMake(r, r * 0.55)]; [rr2 addQuadCurveToPoint:CGPointZero controlPoint:CGPointMake(r * 0.5, r * 0.7)];
            [l fill]; [rr2 fill]; [[UIColor colorWithWhite:1 alpha:0.55] setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-r * 0.2, -r * 0.2, r * 0.4, r * 0.4)] fill]; break; }
    }
    CGContextRestoreGState(g);
}
static UIImage *NDGlyphImg(int kind, CGFloat s, UIColor *c) {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(s, s)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) { NDDrawGlyph(kind, CGPointMake(s / 2, s / 2), s / 2 * 0.9, 0, c); }];
}
static NSMutableDictionary *gKawaiiCache;
static UIImage *NDKawaiiBG(CGSize sz) {
    NSString *key = [NSString stringWithFormat:@"%.0fx%.0f", sz.width, sz.height];
    if (!gKawaiiCache) gKawaiiCache = [NSMutableDictionary dictionary];
    if (gKawaiiCache[key]) return gKawaiiCache[key];
    __block uint32_t seed = 20261128;
    double (^rnd)(void) = ^double{ seed = seed * 1664525u + 1013904223u; return (seed >> 8) / 16777216.0; };
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = MIN(fm.scale, 2);
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz format:fm];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef g = ctx.CGContext; [[UIColor colorWithRed:1 green:0.975 blue:0.985 alpha:1] setFill]; UIRectFill(CGRectMake(0, 0, sz.width, sz.height));
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        for (int i = 0; i < 16; i++) {   // vệt màu nước hồng loang
            CGPoint c = CGPointMake(sz.width * (i % 3 == 0 ? 0.1 + rnd() * 0.5 : rnd()), sz.height * rnd()); CGFloat rad = MAX(sz.width, sz.height) * (0.16 + rnd() * 0.22);
            CGFloat cols[8] = {1, 0.80, 0.88, 0.30 + rnd() * 0.18, 1, 0.80, 0.88, 0};
            CGGradientRef gr = CGGradientCreateWithColorComponents(cs, cols, NULL, 2); CGContextDrawRadialGradient(g, gr, c, 0, c, rad, 0); CGGradientRelease(gr);
        }
        CGColorSpaceRelease(cs);
        int n = (int)MAX(14, sz.width * sz.height / 9000);
        NSArray *pal = @[[UIColor colorWithRed:1 green:0.70 blue:0.82 alpha:0.85], [UIColor colorWithRed:1 green:0.80 blue:0.88 alpha:0.9], [UIColor colorWithRed:0.97 green:0.62 blue:0.78 alpha:0.8], [UIColor colorWithWhite:1 alpha:0.95], [UIColor colorWithRed:1 green:0.90 blue:0.66 alpha:0.9]];
        for (int i = 0; i < n; i++) {
            int kind = (int)(rnd() * 5.0); if (kind > 4) kind = 4; double sx = rnd(), sy = rnd(), rr = 4 + rnd() * (kind == 4 ? 9 : 8), rot = rnd() * M_PI * 2;
            UIColor *c = pal[(int)(rnd() * pal.count) % pal.count]; if (kind == 0) c = pal[(int)(rnd() * 3) % 3];
            NDDrawGlyph(kind, CGPointMake(sx * sz.width, sy * sz.height), rr, kind == 4 ? (rnd() - 0.5) * 0.8 : rot, c);
        }
        for (int i = 0; i < n * 2; i++) { [[UIColor colorWithRed:1 green:0.74 blue:0.84 alpha:0.55] setFill]; double d = 1 + rnd() * 2; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(rnd() * sz.width, rnd() * sz.height, d, d)] fill]; }
    }];
    gKawaiiCache[key] = img; return img;
}
// Nhân vật riêng của tool: bé "mochi" tròn trắng, má hồng, mắt cười, cài hoa, hai trái tim, dây chuyền dâu
static NSString *NDMascotPath(void) { return NDDocFile(@"ngduong_mascot.png"); }
static UIView *NDMascot(CGFloat S) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.userInteractionEnabled = NO;
    UIImage *custom = [UIImage imageWithContentsOfFile:NDMascotPath()];
    if (custom) {   // nhân vật do người dùng chọn
        UIImageView *iv = [[UIImageView alloc] initWithImage:custom]; iv.frame = v.bounds; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = S * 0.22;
        iv.layer.borderWidth = MAX(1.5, S * 0.014); iv.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.95].CGColor;
        v.layer.shadowColor = [UIColor colorWithRed:1 green:0.55 blue:0.75 alpha:1].CGColor; v.layer.shadowOpacity = 0.4; v.layer.shadowRadius = S * 0.05; v.layer.shadowOffset = CGSizeMake(0, S * 0.02);
        [v addSubview:iv]; return v;
    }
    CGFloat u = S / 200.0;
    UIColor *pinkEdge = [UIColor colorWithRed:1 green:0.72 blue:0.84 alpha:1], *ink = [UIColor colorWithRed:0.40 green:0.20 blue:0.32 alpha:1];
    CAShapeLayer *(^oval)(CGRect, UIColor *) = ^CAShapeLayer *(CGRect r, UIColor *c) {
        CAShapeLayer *l = [CAShapeLayer layer]; l.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(r.origin.x * u, r.origin.y * u, r.size.width * u, r.size.height * u)].CGPath; l.fillColor = c.CGColor; [v.layer addSublayer:l]; return l; };
    void (^glyph)(int, CGFloat, CGFloat, CGFloat, UIColor *) = ^(int kind, CGFloat cx, CGFloat cy, CGFloat sz, UIColor *c) {
        CALayer *g = [CALayer layer]; g.contents = (id)NDGlyphImg(kind, 64, c).CGImage; g.frame = CGRectMake((cx - sz / 2) * u, (cy - sz / 2) * u, sz * u, sz * u); [v.layer addSublayer:g]; };
    // bóng dưới chân
    oval(CGRectMake(44, 178, 112, 12), [UIColor colorWithRed:0.9 green:0.5 blue:0.7 alpha:0.2]);
    // "Mây Kẹo": thân đám mây hồng-trắng (viền hồng = vòng tròn to hơn đặt dưới)
    CGFloat cc[5][3] = {{58, 128, 38}, {100, 112, 50}, {144, 128, 38}, {100, 144, 42}, {78, 100, 32}};
    for (int pass = 0; pass < 2; pass++) for (int i = 0; i < 5; i++) {
        CGFloat r = cc[i][2] + (pass == 0 ? 3.5 : 0);
        CAShapeLayer *c = oval(CGRectMake(cc[i][0] - r, cc[i][1] - r, 2 * r, 2 * r), pass == 0 ? pinkEdge : UIColor.whiteColor);
        if (pass == 1 && i == 1) { c.shadowColor = [UIColor colorWithRed:1 green:0.55 blue:0.75 alpha:1].CGColor; c.shadowOpacity = 0.3; c.shadowRadius = 8 * u; c.shadowOffset = CGSizeMake(0, 4 * u); }
    }
    oval(CGRectMake(60, 150, 80, 28), [UIColor colorWithRed:1 green:0.85 blue:0.92 alpha:0.55]);   // bụng hồng nhạt
    // ăng-ten ngôi sao
    { CAShapeLayer *st = [CAShapeLayer layer]; UIBezierPath *p = [UIBezierPath bezierPath]; [p moveToPoint:CGPointMake(100 * u, 66 * u)]; [p addQuadCurveToPoint:CGPointMake(108 * u, 40 * u) controlPoint:CGPointMake(98 * u, 50 * u)]; st.path = p.CGPath; st.fillColor = nil; st.strokeColor = pinkEdge.CGColor; st.lineWidth = 3 * u; st.lineCap = kCALineCapRound; [v.layer addSublayer:st]; }
    glyph(1, 110, 30, 34, [UIColor colorWithRed:1 green:0.84 blue:0.45 alpha:1]);
    // má hồng
    oval(CGRectMake(44, 116, 30, 18), [UIColor colorWithRed:1 green:0.55 blue:0.70 alpha:0.5]);
    oval(CGRectMake(126, 116, 30, 18), [UIColor colorWithRed:1 green:0.55 blue:0.70 alpha:0.5]);
    // mắt tròn to long lanh
    for (int i = 0; i < 2; i++) { CGFloat cx = i ? 126 : 74; oval(CGRectMake(cx - 9, 94, 18, 26), ink); oval(CGRectMake(cx - 5, 98, 8, 9), UIColor.whiteColor); oval(CGRectMake(cx + 1, 110, 4.5, 5), [UIColor colorWithWhite:1 alpha:0.85]); }
    // miệng cười nhỏ kiểu ω
    { UIBezierPath *p = [UIBezierPath bezierPath]; [p moveToPoint:CGPointMake(90 * u, 122 * u)]; [p addQuadCurveToPoint:CGPointMake(100 * u, 124 * u) controlPoint:CGPointMake(95 * u, 131 * u)]; [p addQuadCurveToPoint:CGPointMake(110 * u, 122 * u) controlPoint:CGPointMake(105 * u, 131 * u)];
      CAShapeLayer *m = [CAShapeLayer layer]; m.path = p.CGPath; m.fillColor = nil; m.strokeColor = ink.CGColor; m.lineWidth = 2.4 * u; m.lineCap = kCALineCapRound; [v.layer addSublayer:m]; }
    // hai tay mây nhỏ vẫy
    oval(CGRectMake(14, 118, 26, 26), pinkEdge); oval(CGRectMake(16.5, 120.5, 21, 21), UIColor.whiteColor);
    oval(CGRectMake(160, 118, 26, 26), pinkEdge); oval(CGRectMake(162.5, 120.5, 21, 21), UIColor.whiteColor);
    // tim và lấp lánh bay quanh
    glyph(3, 26, 62, 26, [UIColor colorWithRed:1 green:0.58 blue:0.74 alpha:1]);
    glyph(3, 172, 84, 20, [UIColor colorWithRed:1 green:0.72 blue:0.84 alpha:1]);
    glyph(2, 170, 36, 22, [UIColor colorWithRed:1 green:0.84 blue:0.5 alpha:1]);
    glyph(2, 34, 98, 16, [UIColor colorWithRed:1 green:0.80 blue:0.90 alpha:1]);
    glyph(2, 60, 40, 14, UIColor.whiteColor);
    return v;
}

@interface NDMascotPick : NSObject <PHPickerViewControllerDelegate> @end
static NDMascotPick *gMascotPick; static void NDFabRefresh(void);
@implementation NDMascotPick
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *pr = results.firstObject.itemProvider; if (!pr || ![pr canLoadObjectOfClass:[UIImage class]]) return;
    [pr loadObjectOfClass:[UIImage class] completionHandler:^(id obj, NSError *e) {
        UIImage *im = [obj isKindOfClass:[UIImage class]] ? obj : nil; if (!im) return;
        CGFloat m = MAX(im.size.width, im.size.height), sc = m > 1024 ? 1024 / m : 1; CGSize ns = CGSizeMake(floor(im.size.width * sc), floor(im.size.height * sc));
        UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = 1;
        UIImage *sm = [[[UIGraphicsImageRenderer alloc] initWithSize:ns format:fm] imageWithActions:^(UIGraphicsImageRendererContext *c) { [im drawInRect:CGRectMake(0, 0, ns.width, ns.height)]; }];
        BOOL ok = [UIImagePNGRepresentation(sm) writeToFile:NDMascotPath() atomically:YES];
        dispatch_async(dispatch_get_main_queue(), ^{ NDFabRefresh(); QuickToast(ok ? @"Đã đổi nhân vật đại diện ♡" : @"Không lưu được ảnh"); });
    }];
}
@end
static void NDMascotChoose(void) {
    Class pc = NSClassFromString(@"PHPickerViewController"), cc = NSClassFromString(@"PHPickerConfiguration"); if (!pc || !cc) return;
    PHPickerConfiguration *cfg = [[cc alloc] init]; cfg.filter = [PHPickerFilter imagesFilter]; cfg.selectionLimit = 1;
    PHPickerViewController *p = [[pc alloc] initWithConfiguration:cfg]; gMascotPick = [NDMascotPick new]; p.delegate = gMascotPick;
    [TopVC() presentViewController:p animated:YES completion:nil];
}
#pragma mark - Menu hologram giữa màn hình (nền kính vỡ xanh, nút tròn có ngôi sao VDS)
static UIColor *HA1(void) { return [UIColor colorWithWhite:1 alpha:0.92]; }
static UIColor *HA2(void) { return [UIColor colorWithWhite:0.7 alpha:1]; }
static UIFont *HF(CGFloat s, UIFontWeight w) {
    UIFont *b = [UIFont systemFontOfSize:s weight:w]; UIFontDescriptor *d = [b.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
    return d ? [UIFont fontWithDescriptor:d size:s] : b;
}
static UILabel *HLbl(NSString *t, UIFont *f, UIColor *c, CGFloat kern, NSTextAlignment al, CGRect r) {
    UILabel *l = [[UILabel alloc] initWithFrame:r]; l.textAlignment = al;
    l.attributedText = [[NSAttributedString alloc] initWithString:t ?: @"" attributes:@{NSFontAttributeName: f, NSForegroundColorAttributeName: c, NSKernAttributeName: @(kern)}]; return l;
}
static NSString *const kArtBan[3] = {
@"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",
@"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",
@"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"};
static NSString *const kArtBg[3] = {
@"/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAsICAoIBwsKCQoNDAsNERwSEQ8PESIZGhQcKSQrKigkJyctMkA3LTA9MCcnOEw5PUNFSElIKzZPVU5GVEBHSEX/2wBDAQwNDREPESESEiFFLicuRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUX/wAARCAE4ASwDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDi009iea0LexCAVYAAqQMPWthAsKr2qQADoKZ5ijvUctysalv0HUmmBYzVaW8UErEPMcdcHCr9T2qlcXJ8svO+FPAjQ9fYnv8AyrMmuXmAU4WMdEXgCkBcudQBOC3nt6DiNfw6t+NUZZ5JjmRy2Og7D6Cos0mc0ALSUUlMQtMYZHNGfnx7UyRuwoAjPBpKKKYCUUUUgFopKWgAopKWmAUUUUAJRRRQAUlLSUAFFFFABRRRQA9GKtkVp2V6Y+CSYyQSAcFT2Ye9ZQp6MVORQB29peiUKjsC5GVYcCQeo9D6irgauS0643YiLFQxyjf3H9a3be78xAWGGBww9COtIo0M0mar+eKUSikBPmjNReYKN4pgYDX57Gljui3esrzM1PAWd1VAWZjgKBkk0kSaTXGBkmoJpcbXmJC4ykY4L+/sKbLMln1KS3I7dUi+vZj7dB71Um3Bj5pLTMdzljkj2+vrTuAkszTPubHoAOgHoKjJwCaCduPemk5YD05pDGu2xcDqaFHT6VEzbnJqXOFJpgOPSmO2EB9aM/us+1RFsgD0oEOc/NkelMoJ6U2gBaSiimAtFJRSAWikopgLSUUUALRRSUgCiiimAUlLSUAFFFFABRRRQAU4U2lFAE8LlXGDitwTYdJV+7MvPsw6/wCfaufU81q2r+dbPEPvL86fX0/z60hmiJ/enies5JcgVIJKQGgJveneefWqAko8ygRk28MlzJsj7clj0Uepq09wluphsycsMPN3Yeg9B/Oo7i4SGL7Nbf6v+Jj1c+pptlAZ5NpYKACzyHoijqT/AJ64FA9iWFBDH9oYA4O2MH+JvX6Dr9cVAQcAk5LZ69/epZ5TczqsSFVGI4kP8Iz39yTk+5qG6cBiEPyj5VPsO/8AX8aBEe4M5PZeKaThC3dqQjCKg6t1+lE3UAdhQMjHWpX4jA9aiA6VJMeQKAAn91+NRE0pPGKSmIKSlIx/OkpgJRRRQAtFFKoywHqaAEooooAKKKKACikpaACiiigAooooASiiigQUtFFAwooooAcvWrVrKY5Aw7c/WqlSRtgg0gNKZQkm5fuP8wP+f880wOfWnQnzYTEfvD5k/wA/561CeKaB9yYSU4S1XzS5p2JuUs+taM3+h232Uf618PP65/hT8Op9z7VDp6Khe7kAKQY2qejSH7o/Dqfp70wEySl2JJzkk9z3NSUWIF8tZJj1ReP95uB+Qyfwqi3zyADoOKvXB8q1ij7tmVvx4H6fzqnjbA7nqSEH8z+n86GMbGd8pbsOlO6mVv7q/wBQP60kfypn1NKv/HtO3qUH6k/0pICNeXH1olPz0J99aST75piG0UUUASSjHl+8amoqnnH7q2b1ix+TMKhoASjFLiimAlKpwyn0IoopAK4w7D0Jppp8v+sJ9eaZTASilpKAClpKWgAooooAKKKSgAooooAKWkzRQAtFJmigBaetMpaALUMhXBU/MtWpVEqefH0/iHoaz0bBq9vaJUnTBVvkcHoSOx+o5/OkG6sRZpakeJWjM0PMf8Q7xn0Pt6H+tR1ZDVh11m3ghtRwYxuf3duT+QwPwptrH5jonYnn6d6inkMkzMTkkkn61a0/5d8p/gH/ANf+lQaEd9Jvnc9s4H4VDP8ALb26eoaQ/icD9FpspJPvin3o2zBP7iKv6UgIycBB7ZpV/wCPGX/rqn8mph/1lSKP+JfN7Sp/J6aERJ98Ukn3zQn3x9aWQfOaAGUUUUAWXG6wgb+5I6fntYfzNV6swDfY3Kd0ZJR+qn/0IVARQAsYysg/2c/kf/10winwn96oPQ8H8eKawKsQeo4oGNoFLjjPalCls49M0CFccKfUUypfvQ+6moqAAjAB9aSnkZhB9GP6j/61MpgFFFLQAmOM+tFSyDbFD7qW/Mn/AAqKgApKKSgAooooAKWm5p1ABRRRSAWlFNFOFMB6KWDEfwjJ+lXrH9+klsesq/J/vjlfz5H41Ws8G5RW+652N9Dx/Wmxs8Mo5KyI35MD/jSAsxM0bCSJtpx+BB7EentUpNs53MJoieqIgdfwJIOPb9aLgDzd6DCSjzFA7Z6j8DkVHVWE3ZlPrV+L5NOc/wB4/wD1qzxWhJ8tlEvrj/GoGUjzJ+NSXpzeSfWo05kH1zT7z/j7l/3qBkR/1hqWPmzuR6GNv1I/rUJ+/wDjU9tylyn96Bj/AN8kN/Q0xFYcHNSSjlT6io6eTmIf7JxSAjoFBopgWbEj7SI2+7KpjP49P1xUTAqxB4IODSISGBHXORVu+Qeasyj5Zhu/HvQBVcbWDDow3D/P1qW5UHbKOjikxvtm9Yzu/A8H9cfnTkkRrco5wR0qWURxrvR0HXG4fh1/TP5U2NtjhsZAOSPUURsUdXXqpyKGGDkKVU8qD6UxDwnlzPETkdAfUdj+VREYOKlYOY1lyDswuMdAOlMkHzbh0bmmgD/lk3+8P61HUg/1TfUf1pNn7gyH+/tH5ZP9KYhlJnAz6UtS2kH2m7hg7SOFPsM8/pmgB14uyYR/8840Q/XaCf1JqvUtzL59zLL/AM9HLfmc1EaAEoooxQAUU/ym8vzMfLnFMpANopxpMUwFooopAAqWJN4kP91C35VHVuzXMN03pA39KYEK/e4q3qCD7U8q9JNsn/fQB/mTVMHDA1ozKHgt2PQxlD/wFj/Q0IAiPm6eR/FA/wD463/1x+tR0umgm8Nsf+W6tF+OMr+oH50g5APrVIUlfUpDpWhc8RRD2/oKzx0rQuvuR/7tZjKkI5J9KffDF2/vg/pSQD5GqS+GZUf+8gNPoBVxmUD1NTWGPtsKt0cmM/8AAgV/rUPR1J7EUpBSYhfvA5X69qAIsEDB6jrT05yvqOPrUl4B9rlZeFc+Yv0b5v61CDg5oAQ0UvWigBwrTWCSbSxuQjGXjP8AeAJB/UH9KzBW5Y3Ii06W1m4ktpRMnurABx/6A34Gk2NIxokWSRVboakMXkzAMo2npu9Klu4DbXRC/dPzIfarUqCe13Ac43LUsaIW0y4e1mvEiLW8LBZHUcKT0qzY6HdarZTSWhWR7cjMPRiCOo9eh4ruvCpik0RrKSELLAzRXUTjqT3PsR/KsCEJ4V8U+WsoezlGMqdxCE8Zx3U/55qeYpI5SDO4xnjPUEVFJEYyYz25B9RXWeLtIkS4OrQWskEMjASB8A7/AO9tHQH37/WsCYLNbiQEBl5Gf1FUn1E10KAH7pvqKfMNtnbD+8Xf9QP6U3AEbY6Eg0+5/wBVaj0iz+bMaskrVd09dpuJ/wDnlEcH3b5R/M1TrQC+RpDE/emk/Qf/AF6YIzm60006gDOfYZpCG05VLsFHc4ptT2wzMPYGhjRaYAR7AOvAqjIhjYqeoq+f9YPpxTZovNTj7w6VmnYpozzRTiCMgjBFJWhAlFFFACitCzGLO7PrCR+v/wBas8VpWnFhdH/Y/wAaaAo1poN+mI3dJD+tZlaVmd2nXC+hz/n8qSAqys0M0c8fDqQw+o5FW7xVW8l8v/Vs29P91vmH6GoJV3RsB1HIqeO3+2W0Dh9pRNh/AnH6YqtmJGYOlX7k7oYT6r/QVRq6x32UJ/ukrUDIrf7h+tSXQzbQN6ZU1Hb/AHD9ankG60lX+6Q4/karoLqUpRhs+vNPnGJEcd+aJl/dxt7YpzLvtVPdaAEuhmONh/DmM/zH6Ej8Kq1dI8y2PuufxX/62786p0MYlSRRNJvKDOxSx+g60wCtG1f7HNb30QV0DYeInvj5lI9GGefc+lSxpFICtdYzLp0F/GMm2cW9x9D9xj9Rlf8AgIqDVNOGn3myMl7aVRLbyH+ONun4jofcGtXwhJE2pS2FyN1vfwtC6+pHI/Hg1Ld1dDSs7Mhv9Onjg8qaJ0kjG+PI+8vcA9//ANVGgQS3dwiR201ysTBnSFdx259z6100aTvaS6HNbyT31ngwyjCr5f8ABIWJ4H8JHNc08D6bq4SSWazjkby5jE2GQEjcPcdD7jFF7oq1jX1fWILbWo7htNP2gLsuIpJEIde24KThgentwar6jqV3rOmME0yCCziO/ei8rjrg8fjgVu6n4PsItEuFsIT9phHmrKzZZ8dQT0wRn8cVzukamLdQMho2GHjPf3rF36Hbh6UJytIX7XrOs2MkLXZNtGgVwcKGA6ZwOelUdE061vdTFldqokl+WIuxHzj+Hj1rVu57W1dobMqkEqq7c8Z54/Ko9EbTJLq/k1GZo1kjEcAjUtL5hYEMgHcFQaItrU6MRQpwgrbnPatZix1C4tkGFikKYznGPeoLsfLb/wDXFf61emjudU1XY/N1czENldvzk88dvpVG6haJYcnKsmV9vUfnXQmeOyBBl8noMsfw5q7qR8tLe37xx5b6morWPe4GPvMqfmef5Uy/l869mcdN2B9BxTQdCvTlGImPrxTKlYYhAoAhqe0/134VCBkE+lT2n+tP+7SewLctHl1A6jmnGhQFHFJIwRCx7VkaFS6K+YAB8w6moM4OR1pSSSSepoQBmwe9arYzeo2kpxGCQe1NpiFFaVt/yDbo/wCzWcKuQxo1hcMRllHByeKEMrVoaY2UuI/VM/zqm0WYlZeoXketTaa4W8Rc8SAp+fT9adrCRIDmn2swgRkPZjj6VGv3R9KZJGWbIq2rkp2ZWq3EN1rKv9wq/wCHQ/zFVBVu1YK43fcYFG+h4/8Ar/hWZQ2Dq49wasouW29nBQ/j0/XFVYwY7gq3XBU/Uf5NWSMrwcHsauKuiHoyuF32mMcj+YotiGjZT/nNT8efIQMByJAPr1/XNV418q6ZOzDinbYGLBkb4z1U1UZSrFT1BxV2Rdk6SDo3yN/SmXcWAJR9DQ1oCepXUV0/hvRYL/VLESx70A8yVT0ZQM4P44rmkGa9R8FWBispLxhgyYiT/dHU/nx+FYydkaxKl94YLWDaTu3+WzS6bM3XnloWP6j169jXDQyyWN2kqgrLA4bBGCGU9P0xXtEsCzxGOTODggjqpHQj3FcN410N42GrRoMswS52jgt/DIPQN0PofrUQfQqWqudLewG7itdUsF33ESeZGo/5bRMAWj/Ecj/aArE8W21vfabb30HzNJhQQPvrgkceo/xFangy7+1eHYUJy1s7Qn6dV/Q/pV290WG9cBnZId5lKJx854JHoD1Pv9aWzGefW+oXN3aCC4uJZFiGzYzkjHbimrp8Mr7UhLMeyZJ/SuwuPDFrY3sWoWlv50ScXNs5Lb1/vr/tL1x35710EEcMUY+zJGiEZBjUAEevFF0Um0cJaeDJ7jDSQ/Z09ZWOf++RzXU6P4estIdZYl8ycf8ALVh93/dHb69a1aMcVIObZ5zp1v8A8V8iY+5dyt+W41g6tHshth/dDL+WK7Czh2fEO5/2Xlb81B/rXN+JYvLkK/3J5F/U1qmZvYzbD5GRz0QPKfwHFZwBYgdzWkg2Wk59LfH5sB/WqUC7ph6DmqWwn0ISOcVOy5Qj0Gag7/jVtBubHsaGIrRjJZf7ykVJan999RTI/klX1Bp6gx3OBjrxmk2Mu1Uu5MkIO3Jps80quVDYHsMVB1pJDbChTgg+lJRVkEk4xJn1FR1K/wA0SN6cVFQBNbxiW4jQ9GOKlg3G1uhuIxHkjHXFMsztu4j6OKsbPLvLmD++rqPxGRTGKgwi/QVBNGY2EsfGDnjsfWrCHKKfYUH860aujO9mMWYTFmA25JJHpT6rMhgk3p90/wCcVOrhhkGhPoxPuVKtW4zwaq1bt6zW5bEmGJwx6jBPvjg/pVpRUVymUEo6ocn3HepIx8g9uK1irGcmIww6k9sj8D/9f+dRXabVWZesZyfp3qy6FkIHXt9aRCHQHHDDkH+VPl6BcjZBLGVzwRwfT0NOjxLHhx14YfzpIFKAxnnyzgH1Hb/PtUgGyXPZ+v1qrX1J8iPTtKnvdVhsIeXlbCt2C92P0Gfyr2e3t4rS2it4BiKJQij2H+c1xHg9I/tM0kR/09FzGpOBJH/Gv1PH5D3ruo3WRFdDlWGRXHV0lY6YbXFxTJ7eK6t5bedN8MqlHX1BqWgVkWcd4St5NH13VNHmYnCLKjf3wDw34qw/KuuIrN1G28rXNK1FBgh2tJj6q4O38mGP+BVp0276iQDio0iWNdqDC5JA9PYVJRSGMxS0tJQBzDQeX4+kb/nra7x+QU/+g1yvilllur7ZyEuyPzHP65rttWdbLXdO1B+FEFxE31C71/ka85u3Z4bnecs6iUn3Dc/zrSImQTDFldf7kY/8f/8ArVVs1+834VbuObS5H+yh/J//AK9V7QYhz6k1XQRRYYcj0NW4/v8A4VBcrtnb35qaI/Mp9RijoT1IZ12SkjvzT5h92Ue2afdLlAe4NJFiSHafoaQyCf8A1p+lRGnPnd83UcGm1S2JYlLRQKYEsfzRuntkVHTkba4NEi7XIHTqKAFjO1sjqOa0dRUi4EydSFcVmr1rVz5tlBIeSmYzTWoFeI7o1I9KfUca+VI0f8J+Zf61KK2WqMnuIVyMVEbYE8HHtVjFGKbSe4JtGeKtW/aqeas2zfMKxW5o9jQA9ajhXZmM/wAHT3Hb/PtUo6Uu0Fg3ccfUV0JGF+gmKaFKyEY4bkfXv/jUmKWqsK4zZ8wYdcYP0pxUMCD0p2KWnYLk9rNJbyRyxOUljOVZeoNei6HqyarbswCpMv8ArYx2P94ex/Q15qpwa0dN1B9OvormM/cPzD+8vcflWNWnzLzNac7Ox6bTqZkEAjlWGQfUU6uA6RssaTRlJBlSQfxBBB/MClNLSUAFJRRQAlJS0lAHPeNSg0EFh84nQp+uf/Hc15/cLlPrlT9CMfzxXYeNLsSXMFoDkRKXcf7TdP0/nXIuPk2n0xWkdhFWRs2z5/iiP5jDf0pluMW6UPk2rY+8oPH86S2ObdPbNMRFepwrj6GooW+Uexq46h0KnoaoAFHKNx2NNbCZbI3Nz0AxUEeYpih6HpU8RygJ696bcR7l3L95eakZTkO6Rj702lwdu7tnFJVkCUtFFMB2OAaf9+P3WhBlTSj5GoAYBzWhYNvSWAnhxkex/wA4/KqJXB9qmhcxurr1BzRewFhk3DB4IPHsaVeSQeo6ip5FDESp91+fof8AP8qVItxB9K1TIaGKhNSCKrMcNSiCncLHK05XKEEU2pFTNZFGnbyCRBzzU9Z9u3lsB2rRByM1003dGM1ZhSgUClrQgKWiigApyviozS0DRcttWu9N+a2uZkiByyK2RjvgHj8K7bT9Q1S4tUubc2WpWzdHik8twfQgjg+xrz3qCD3GKTRNQutNuvMtZzFkhW5+U/7wPBH16Vx1qavdHRTk9meof2zFEP8ATre5sv8AaljLJ/32uR+eKuwzw3UfmW0sc6f3onDD9KwIvEV5A2y90yVXHBaLI/Qj+tSLPp99L5h0m5Ex/wCWqW5Vv++lINc1jY3aWqIs5doMN/eRZ/hk2yY/BwT+tWIFmSPbPKsz5++sezI+mTSAkqrqF9Fp1nJczcheFXPLt2FTySJFG0kjBEQFmZjwB615/rusNqt1uXK28eREh/mfc/p0ppXAzru5kuZ5Jpm3SSMWY+9U2NPZs1ETVgRbcOx7Nz+NV4BsMkX91uPoamllSNcuwUVntO9xNiAFcjaW9qBMuNKN2xfmbuPT61FNCWG8HLjr71LFEsKBV/E+pp9AblW3fkr60+4bbC3vxSSR5csnBH60xz5zomCMcsKBDFjIiwejDP0PaoK0cZqnNGUc+h5FUmS0RUtKBSqOaoQ+PrUhjLpleq9vUU1VKnB7VYhG2XHrSQEMfowyO9PMLRtzyp6Gp5LfHzqPl7j0/wDrVYt08xdpGceveq8gG2ZBBikOFbofQ1fihKnDDkUyOzx0q9EMKA3UdDSTsAiR4FP2inYpaLgcUKs28e4iq4q7Z9RVrViexM9plMr1p1s5xtbqKsg8VG0YD7l4NdFrPQyvcdS0gpa0IYtJS0UCEopaKRQ2q8QAuZoyOGH6GrFQuu25ikHRgUP8x/WokupUTv8AwZq76joaRTOTPaYiYk8sv8J/Qj8K6MMT1JNeceDrr7JqkSk4S4LxN+JJX9QPzr0QGuCpHlZ0xd0SZpM00uACSQABkknAArjfEHiMXYa1smIt+jv08z2H+z/P6VCVyhviLXft7/Z7Zj9lQ8kf8tT6/Qdvz9K5uR6ZPcrGMuwUe9ZVxquciFc/7Tf4Va0Fc0JJVRSzEKPUms+fU+qwjJ/vHpWfJJJM2ZGLH3qW2tWnbjhB1agVwjSW7l5Yk92PatKKFIk2qPqe5p8caxIFQYAp9A0NpCcDJ6ClNMfkAepoARB8oz1PJqNRlmf+9wPoKfIwC4JxmmeZx8q/nxQJskqGYh1wOSPSlOW+8c+3alxQK5WC5NPVKmEWTxViO2Zu1UIgWMuRgc1aigJKtjoRVy2tNrqcdKvLaBeg47UAV47YAU5LUIcrxV0R4pStWIgC4p4GKXbRikMKWiigDi6s2rYcVXxU0A+cVa3JNYdKCKRegpc11GIgpaWiqEFFFFAWCkxS0UANpGAK4P1+lOpGXKkeopDQtqzRpGynDrhgfQ5z/Ou+PirSVt1ma7XewyYUUs4PcYA9fWuCHHSmyyFYnYnoCaxnSUtzSM7Gnq3iqfV2MNujR2w/gJxu92Pf6dK5+4uJlkK7wOMnaKltU2wgnq3NUrtszuB64rFwUY3L5m2NiTzZTI/3V5JNU7gL57MgwrHIq/MPLiSH1+Zvc1HGQsoZhnt0qZaKwLuR21iXw8uQvZe5rSVQqgKMAdAKh+0L2Ummm4c9Ao/Wsy7pFmkYhRliB9aqmWQ9XP4cUwqGznvTsHMTmdOi5b6VEzszZ+79KYGHGTzS5z0H50CuOCjOe9LQqs3/ANarEVszHpQIhUE9BU8dsz9avQWPtWhDaAdqYFCCy6cVeitAOoq6kQUdKdtosFiFIQKlxTsUpqgGEU0ipKQigCErSYqUikxQBHiin4o20AcTirVsmXFQYq3aDmtI7kvYtinCkpa6jIKKdRTEJRRS0AJSUtFACUhFLRQA2orsboNg6uwX8zUtIVDEE9jkVLV1YaADHA6dBWbEvnXpPYEsfzrT6VTsY+JHPUnH9f61E1dotDb2PAWTsOD7elVMj1rYaMSIyN0YYrF2EEg9QcGsasbO5UWO3Ad6N4oCZp4izWVhjNxPQVKgJHNPWE+lWYbUt1FIZUERzU8dsW7Vox2XPSrsVmBjigDPhsunFaMNoB2q1HAFqYDFMCNIQvapAAKXFLQMTFGKWigBKKKKYgNJS0lACYpMU6igBu2jbTsUUAcUVxVm06014yKntE5rSO5L2J8UlPK0mK6jIAKWjFLimAlJS4oxQAlIRTqSgBppM0pqvJcoh2r87D06D8aTaW4E1GaoG4mkPysFH+yKA0g/5auf+BVk6qK5TQIyCKSOPYmPc1UWSXtI344NSrJOf4h/3yKPaRHyssgVnXMOLp8dCc/nV1Vnfjd+QAqxDYljluT71nOakrIpKxmRWrN0FX4LD1FakVmq9qtJAB2rEqxlrYDPSrUVmB2q+IgO1LtxQOxAsIHanhcVJikxQAmKMU6koEJR2oozQAdKKaaM0AFFITSZoGOozTM0ZoAfmim5pd1O4DqSjNGaBGJNaegpIICta5iB7UggHpVJ2YNGcY6aUrQeCoWixXQpXM3EplTSYqyY/ammOtLk2IMUYqby6PLpiICKa2FBJOAOpNTsgVSxIAAySazp3aduhEY6D19zUSmooaVyOe4MmVQlU7noT/gKgVC/bCdh61OkBkbOPl7e9XI7Q+lcspOTuzRIpJEfSpltye1aUVl7VbjswO1SUZUVoT2q5FY+orTjtQO1TrEBQFilHZgdqsJAF7VYC+lLtpD0IwgHanhaWigBuKMUtLQBGRTakaoiaADNJRmkJoELSUmaQmgYtNJpCaaWoAcTSE0wvTC4oAlzSFqhMophmoAnL+9IZcVWaYVE01AXLvn4o+0VnGbNN86gVzoNtAWpdtOCUyiIpkVE8IPargSl8umnYRltBTPJNavkg0023tWiqEuJl+UaURe1aX2b2pskJSMlfvHgfWq9oLlMK6Rp5PKX7inn3P8A9akWxJGMfWtmKzVABipRCo7VjKV3cpIzIrADHFW0tQO1WwgFPxUjsQLAB2qUIB2p1FAxMYopaTNAhaQmk3UwtQA8mm5phkxTDKKAJc0bqrmb3phnpDLLMMVEW5qu09MM9AFktTS4qqZxTDP70XEXDJTDKKqGf3qJp/egC401RGeqbT1EZvegReM1RmaqRmppmoAuGamGaqZm96YZaALbTe9Rmb3qqZaYZKALRmpvm+9VDJ703zaYj0YJTggqQLS7aVyxoWl20/FFFwExRiloouAmKhmwWA9Knqs7ZYmgBuKKQtTS1MB1GaYXphkxQBKTSFqrmbHeomuaALm+meYDVBrn3poucI7/AN0UCLstwE4HX+VV2ufes17r3qF7r3oC5ptc+9RNdD1rKe7x3qBronpQK5rNde9Rm696yfPJpDOQPekBqG6HrTDde9ZhmJ70nmEnA5NFhGibn3oM/vVANjrQ0qr1PPpTsBdNxjvULXOapNMWPXim+Z70WAtmY+tNM3vVTzKPMosBaMvvTDL71W3mk3mnYCyZKaZKg3UuaLASGQ00uaZyelO2N6UAG40mad5Z9qPLPtQB6pS0UVBQlFFFAwoNFFADJH2Rsx7CqLToP4v0oooQEbXCf3v0qJrlfX9KKKoBFl8zO3t61DPK0Qyw+X1HNFFAFKS9HrVd7yiigkha7z61PLKY9OBP3pWGPp/kUUUgM8ysaid2PQ0UUxEBY96TNFFMBydc0xmy2aKKQDgpPXgUvmIgx+goopgMaZj04qPNFFACZpCaKKYCZNGaKKAEzS5oooAeiF+nT1qVYgOvNFFAD+nSiiigQlFFFMD/2Q==",
@"/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAsICAoIBwsKCQoNDAsNERwSEQ8PESIZGhQcKSQrKigkJyctMkA3LTA9MCcnOEw5PUNFSElIKzZPVU5GVEBHSEX/2wBDAQwNDREPESESEiFFLicuRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUVFRUX/wAARCAEsASwDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDycEhsqMHHanAYNMzzSj8gKAHsCelIc03dwRTg+1cLwxPX2oAGUdRj6U3HPalHzdB25pDjigAznrigjjORzSd/SjpkUABooAypJ6D+dJnmgBxIJ9aCOeOlNz6UZ4oAUtkYPbigH5SKTOetGD1xxQAucdKTFHQZx16UUALjmjpSfQ0vXvwKAE4ozR0NKpAOT9CKAEGBSgZ9Pxo4ycdKM0AHFGeaSjr05oAKXOeozzRn2oHGD2zQAoxR0ox6fnSHI69aAHZANIeKUHHXpSUAJkZoNGeaSgBep4H5UZxRQDzQAvXgUlGecCigA96Mj0o7Ypdp/wAmgBuaN3HSl2EjK8j27U0/nQAu4nrSdfSlJLZJpKAF3EZxRmkzR6etACk5+nYUlFFABn1o7CiigBf60Hg8mkpdxIAPQUAA9c9KTNGflxQCR0oADkdaBSnHXOc9aSgApcZHBpCMHrR0FACntSdaCc9aKACl6nmkoHvmgAzRzRSjrQAfjRkniko56GgBTz0xxxQM55oGMH1pPpQA4elIetH6UH9KAFzxikyMY70DOOtHTvmgBMHFOJXPy5/GkP1pQBjr9M0AJnIoopcZ7YzQAuQp4JPFN4PU08qFOGQg/WpI/suweYZN3sKAIC5JJzyTnigknk9TSEe9H40AAoz27Uo60mKAFIxj6ZpKPxooAcdoAC9e5NN5OTQcdqPxoAKKKKAEpaOo5NBGO9ABRjNGKMUAH1ooIGB70UAA96B1xRRjPegA6de1FBHvRQAUY7+/U0UY4oAUDPejpj3oxRx60AC5ByAPxox0FAGQefw9aCCOtAABn3o9aT8aWgA4xR1OKO1H40AKSuMD86TNAFAGaAAkYAo/A0uBxz9c0n40AOBHTafzp2EIIPB9cZpgOe/NIB70ASN8xB3A4GMnNJ5T+3/fQpoGfpQVHr+QoAb2ooooAM/pQRzSUvUe4oAMUlL1pKAFwKDRSUAFLSUuaADtRRSUALSUtJQAuOKKSloAXA4z+lJQOuCcUUAFFL1ooATvQOlGM0AcdaADBxntRS9QKMcHigBKKKKAClHNJRQAtJS/iKSgAzS5NJ3pRzmgBKXpzSjjHFGcntQAdDnv6UmRjjr60ucDGFpKADtzS8jpScUufWgBvIoPXNGM0DpQAYzR06GgUH2oAMenQ0YoFBGKAEoopaAEpaSl4x3zQAcmjFGaKADpRikpaAEpcUlLmgAxSUtFADkXcwBpSpWkX74+tT4yMGgCDHGPWkIwakKZ4FLtJUgg5H3h3FAEQpQMilZSuR/WkWgBpFA4PIzTztz1P5U0+1ACc0pWkyfWjvQAuKSl6il4x9KAEGc4GKOTRkUvPYUANNLj86OeTmkzQAuDjOKNhwD1+lKOvJoAOcDJ9hQAmCeMdKUgj0pDkcVIkLsuRgfVgKAIqX7w46+lNooAXtRS9frSEetABS47d6cE/clschsE/hTPagAxgZpKKKACjrS0lACj3FJSnpxRgigAoBGCCM+h9KKKAEoopwchCmBgnOcc0AJR3oApRQA5M7l2rk54GOpq1suOSwjTvg4GaZbR7pIuOBuP5DNTpbu5AUEljgfWgCBkkbG6UfQZp4szJG8gZpGTlhjnb6g1fOnzRfvGjbagyWIyOabGmxt2AQOx/wAKAKy2KuWEYLdw2e3vTLmxKfOgIToQ3VD6GtTyAsqNHgQv044Rj2J7A/56VOkbrlWVcgEEMPTsR/n9KAOfKll3YGR1GKiZRyQPrWlcQFCJYx8oPK4+77H296qTIOHX7rdvQ+lAFSlxxUoi3NgVKkQ6HBI9O9AFU4zxmjBxzxn1qaVdpG0Yz6VAfegBRge/1oLFqSgAnoKADJp271FJt9T+VTxQs8UjrwEGeeTQBHhW/hx+NT27RQyh5AXA7Cq7ZU4PbrRkkc9qAHTFTKdqqo9F6VETSnuSaQjnrQAlFFFABTtxPU9OlNooAduxGV7ZBptLnikoAKKKKADHpTsZH0702nxkJIpYZXuKAG4xxQT065p8gCsCv3TyKYevrQAlFLRQAlFFKKAHDOAKTpxU235V4/hzTZxiQ8dh/IUAaul2ElzcwRrwGjdgT24HP6iu60LQFjlLjAKDLOeST6fz/KqdhapBNZRoABFYliR/eZgOf++a6vT5obeD5yx3n5htz+FACxaAjRltoXzPmYLxn8PpWTqvhVIUL2truXOWBkHHvXSHWYQP9W59+BUEmsFkIWFcf7RJoA88W0mtnaCe2QxyDBDHOR6cd6ls9OEs4t5HYhsiCYAAyAdVOc/MB+Y+lbWsG4mRwAqxnsByvcfrVKyV538md25+b92dvzDowx0NAFO/8OvboZrQyOR94MO316fnXNzQqrN5YJT+OIcleOor0+1V3Qi4h+0ED5jk8j1xXJ+JbNbadZYLaSH5icIp6dfzFAHIbfKkGTlGHXHUetPwUfnORU0sscsZD/Ic5xjv647VFvQw5JBZDj6j/P8AOgBssJdMqMj2qkyYyG613Xg/TLTW7WeKZiJYzxyQNpHBx6gg1neKfC02lSNLFGDbPnaQeRjnH86AOVLAnpnjFIWJHNOETk4Cn8qeLd2G4gAdxkCgBsS/Nlhx6VYDNGrY4LjqPSo1DSS7pJFz0znNWfLjHWTt1C5oAoEhmJYcmgDirLRRKcktjOOgpmYlGBG2euS3/wBagCHYwAOCM9D60bCeit+VSl0wCIxn/eNPMjEDG0DHQMR/WgCpRRRQAUcUUUAFLSUfSgBe1JSk8AZ6UlABS0lLn1NAD0II2N36expvTIIpOhoJzQAUfhQPrRkjvQAlLignJyTk0qY3rnpnmgC5JlpDgE9AP5Ul1EVvDFnP3F9ugp8EturkySOT/sp/iamLRnUhcpEWRWVhHIcE4A64+lK9hqLlsd9aRgzzOu0BQiKcZzgE/wDs1XAlzJx9rjQ+0I/qa8+XxLfwAiFIowSW5Unqfc1Xk8RarMcfa2X2QBaYNNHozQugzNdzkegIQfoKr/2tplkSZLmNSvBJfc39TXn7SXMyebd3EsvcB3Jz+dUJG3EnP/16lSu9DWVLkjeW7PRv+ElgvXMdhbXN03+yu1R/wI1csdNuLi4R5FihxlvLjJYjjPX/AAFcn4fj1q6t99hfKio+3ZKMgcZ9D611+kReJYH80pp0qj5QWLKSOM4wKoxOs060SLMocSK64AxjFJrFl9vsniVsH+H0z/WqkE+sIS7WdiAfvBblwD/45wavxy3h+W4itxn+5Kx/mtAHjuqWRs7tlMZVckhfT2/CodPhWe8S3YgJMfLJ9M9D/Ku08X6WTJ5qoQHOc54DVxdo3k38LYOUlB/WgDc8F3Emm6+0MwK5byZBnoScf+hAfnXoeracl9YSREckZXPrXG65pbW/im2mj+VNQUqG9JQOD+YU/nXe2c63unQ3H3RLGGIHYkcj8DmgDw7WdKks3fAYCNtu0nkKen5Hj8B61mxLx049eleu+ItBS73SR2+6UKVcD/lqvcfX0PqBXBRaIf7P1KMkvJasssZ6bl5B47cfqMUAc6gVTgkkhuw4q0GJUKQAB2quAd0i54OGANWAvByKAGMOM44/nUDjDD+dW1GeOT7GmSR5XOMY5xQBUOOpx044o5IGB+VK4xSMMYwQeKAI6XHJwcijFJQAUtJRQAuKO1JQKACiilzmgBKWkooAX2pKX6UDgg9aAADjPailOM98UnGe9ABSqKTjFOTqOM+3rQBctdNu7vm3gZgP4sYX86bP5lvPJFIf3iNtIznmvTvD81pqOnREKPII2jHHln0P5/yrhtZ0ibZd6qiloDeSRZ9geD/MUDTa1RWhKzoFkUZx1Jpos3Ex2xd+pFVYSM/KeR2rShunCFDll6ZB6VjKLXwnoUq1OStVdrFO+Pz4yeBjFS+GrZbzXraB1DK+7IK5H3T2qKeElgXzluR710fhPS3tb03stvICqERKynkngn8BmtIqysclep7SbkjutM0GysVIgjChm3MqjjOPQVuRW4TG1No+lZMc0wwZJWbJBwOB9MCrdtZSB1dd0a4zksQfyqjE0hDnALfgBin7FGcc4oUHbjcSfU0oOTjjJHbigDP1exW7tHVgDuH5HtXl13ZrDqCOVJ3kAgdj9K9fcbkIxkntXJXukCbVGIUbmUyBc8Zz/j/OgC34msmuNBaZBiW0KzoQO46/p/KtTSyDFIE4RyJY/wDdf5v5lqspGHtwsnRkwR6gjmqehwmCwjhOS9sWtye+FY4z+GDQBbaAOXyPvDHsK53XNMW01SHU4IiwkP2a5jQfeDdG+uePfNdSPpio7i2S4hkicZV1IPb/ACaAPAry3W21GeFWDIjFFI5yAeKaCAvTPUdK9M8YeEoLq3l1GApFcxoXkO3CygDJz78V5q0TRsVcFSByCOR9aAGj7oNB5yBzR04PQUYx/wDXoAhljAXPGKrFeeR1qy58xwp7HJ/wpQgPJwPrQB0EvhaHYQkkgb1AHNc5fWE1hN5co4PKsOjCvSV+f72Mkc571l6zYR3lqyuRuxuVvQ0Aef0o4OetOljMcjIcZU4NMoAXNJSnnFJQAUYoooAKXvSUUAKOKT60U7I2gBRnuaAEox60dqKAAD2qZNrrhx7Bh2qAVPbEb9p53dBjvQBvaPcX2hXCXMTbYHxukxujcejDt/Ou50+2updChtxp0MkUifvC052ybiSSMKe59e1YGjQPDD5aMslvIBvhbjcOpANddpNuFR59DkMILfvLGYHyw3fHdfqOPagDk2+Hlw0rMZTGvVQsTMR7bjjNaEPg14VCk3Vxj0iEZ+mQOR+NdxbX0chWOaNra4/55SDr/usOG/nV3GTwfY0AchZeG/LIMVqkDE5LPw358mtm30NIyTLKzFieEG3H49TWtjgZGQO9Ge2aAI0hji5RFU8c/wD16kBAAIA/GnDqOlAO3OBnjHSgBpPHHPGKU5xSgrnJGR6UhxycdaADv7+3FV3gDTh8c+9WOCfxpCOenT2oAUKegxUccWyaaQHHmYP4gY/kB+VSZwOOR15pO/rmgBQfqKQjnoPrilPPpScj60AZevJ9ptI7Ff8Al7kWFsf3fvPz9AR+Nc34y0CK7iW6hjxcswjXH8ZLBVU/QZ5rq1Xz9SeRhhbdfLQ+rnBY/lgfnUWoqslxaI2MRM07ZPTAwP1b9KAPEZkMUzo6FWUlSp4Ix61G2NuATk9AatajOLrUbmcfdklZh9M8VU4yMfSgAVcKAexzmo2yD91j9DT2OAKhaUg8H+dAHpSOuf5gGszW7g22nTuv3tuFIHc8Vh2HihgQt6uR/wA9EH8x/hVnVb6K/wBNlELq4I3fKfT2oA5I0lKaTPPNACkljk8mkoooAMcZo7UdD0ooAKKKKACijtR+NADhwc9RQ67Wx27H2pPenglo8Z5XkfSgCOlHBGaM0UAdX4b1YOwt5D+9HKk/x/8A167uwuSjB1OVPXtkV40jMjBlJDA5BHUGu+8Na4t7GUlIFwgyw/vD1FAHpsLpdW/IWWNuqsOR9e1SRQmPAjkYJ/cf5vyPWuetLtraTcvzKeqjvXRQSpNGGQ7lPp2oAlJxyDxRnHQcYxQPY5+tJ9KAFAJPt6UYwc0nPHNHUAN+tAARx3PGTS8/U59KO3NAHI6elACdRz+FABI56e3aj8s/Wg/lQAp5HPGKOrcc+xHWlXg+mab1xnH0oAU49frSDI759KCxOS1HHHpQBHDGIotvXHJPqTyf1rn/ABnfCx0K6YNtlmURIeepP+Ga6JmABJA+teVePtWN1qoso2IitR8wB6uf8BgUAciTk47UhbjnPNL1NJwaAIZXwPSoMjvTpfvUygBM0A4PGRSUUAL060lFFABRRRQAUUUUAFHaiigAooooAKUNtbIpKKAHsuMOn3T+h9KdtEi5UYbuPWmIxU+oPUHvThgHcvK9waAGEVLbXMtpcJNA5SRDkEU6WIlBIDlD0Pp7H3qEjBx3oA9N0LW49TtAwIR14kTup/wNdJaXz20hwQyE8r614xp2oTaZdpcQNgjhh2Yehr0zSNVh1K1WeJs56r3U+hoA7uGZJow6NkGn5+Xkf0zXOWl41tICudjfeXPWt6CdLiMOhyCOR6e1AE349KTIGOx70uc8dM0o65PAHXNACdBzxijqD3pOg9MelL0684oAByP8KOPpigdeT+VB4IH0NABuwT70gI/Ol7nH+cU3g5z0NAC7uMZ6UdWyRx1IHFPSMOGIcDaM4PeoycZ44oAparctZ6dc3SDcYY2cDPoM14ZNK0srySEMzEsSfUnmvdb4p9mdZOUZfm9wa8HlKiRhGfk3ELz2zxQA1iPpnqPWmswAPPNRtNt6HJqFnLHJoAHbcab+dFHPagAI25BPPoKbU8ssTyuViwpJIwcEComCg/LnHvQA2ilpKACiiigAoopygk7R3oAbSnrT2jKnBHXpTSuO1ADaKWkoAUe9GaPwpKAClU7Tnt3opKALVvN9nkKsS0TdQP51Ne2fkgSRjdE33WHQ/T/CqR+4p9OK0dLv0iza3ah7aQ9D/CaAM4rV/SNVl0i7EqfNG3Eif3h/jVjU9GktH8yEGSFuQe/09/rWa0e0Bv4W+63r7UAerWF9FfWsU8LB0cdenPpWlbXT2r7kbjuD3ryzQNbfRbr51MtpIf3kfcf7Q9/516XbtHcW8dzbyiS3kXKun9aAOotrhLlA6Nj1U9qmySvf1rnYhLbkTQtkDqR0HsRWxaXq3S4I2yDqpPT6etAFo/nQecikOcc9felOPoPWgAyc4zgdKVj8xx2puc8Ue+Se30oAXHt7UmRjj060jcDORTWfbyeOOeeKAHk4Gcn04qpeajbWKF7iQrx8oGMtj0FZOo+IQjGGyUyzE7QwGRn2HesDU5GgtXvL198g/wBXC3O5j6/4dOKAMjxb4snuHkt42McTjiMccepPf6Vw5ZpOB0qxcu11cSzSsXZ2zknOfxqAuE4x+FADSoXryaYTk5pScmgHtQA2nLtA5pDjsSfrSUALgADn5j29KTB6dO9Gevr60Hj6GgBKKD1ooAKKKKAClyPSkooA0beSOQJ5qbh0YdzVi40iVIhPADNbld24DlR7isuKQo3sa6LQtUa3mSInvuQ9wf8APagDFexJgM8HzoPvp/Env7j3qs0eAGByp716SugW2qqL7TGW1vF5aNeEf3HpmsPUfC8xLtAghuTw9swAVz/snpn/ADx0oA4+lXb0YfiKmntnhdldWRlOCrDBU+hqHHOKAHmE4yhDD26/lTCP/wBVODbSQOnpUqxtOCyDeRyQOoFAEC8qw/GkqUKN2Rx9abJC0Z6fKeQfWgDf0DWggWyvCDGf9W57ex/pWpfaGgV5bdRIj8vD2b3U9m/nXE9K6rw5r/zJZ3rAg8I7foDQBkT2BtnUl/8AR3Pyylclf94Vt+H9Zu/DN2izqXsZ/mKjlWH95D39x/WuinsIpkdhGrK+S6HgNkdT6H3rKSzbSgymIXulSsfMt5esR9Qf4T79PX1oA9CtxDcxJd6fICHXK7WypHt/h/KpPKjlbPEE4PbgH/D/AD1rk9KMuiJ9q0mVr/SHOZIsfvYD346kjjP+TXaW1xb31tHPA6TxOuUccgigBYrh0IS5+VjwrD7rVZycj0OOSai2DaVGCh42tzikRTH9xsp/dbqPp/hQBNk4wDx1zSE7R+Pambhg5xjrVK71GOFxDGPNuGHywpy31PoPegCe5u4rSMvKwXqFA5LH0Fc3LeX2tkmNfJtG4Bbof/ivoOKvjTHuZvO1KXe44ESHCqPT3/z1qlrHiOy0JPLXa84A2xp1H19BQBMsNppdqZpGCHj5m++5PYDt9BXAeJNZa/TzFHlxFika5646n/P8hUGqa5e63cjeWbPCovQfSsTUpN1x5a/ciUIMevf9aAIGc446VGaBk8U4KaAGA8YpSCOtB60A46GgAJyc8Cko70GgBwBfAAFNyMYFS748MPLJBXjnofWovwoACcnJpO9Kcds0lABR296KKACiiigBRUschHfkVDSg4oA6nRtdmt3Rw+GVst6N/wDrr0SxubLxDbAyIvmp9+MnOO3TuDXi8crIwZTitjTNXks5lmjYhh3B5oA9Dv8AwvDfHbG6xzquE8wbw6+mf4l56Hke1cVqnhOW2kcKvkSgZ8l3yGHrG/cex5Heu40TxNb6vEscyqsqnJA6/Uf54remhtry3KXAWeM85XnHoc+vuKAPCJLVon8ucGNx3Yfz/wARTHimtJl3BkYcqwPX3B717BqHhSyv49r5GPu47fh2/CuWu/CV5pbOhgF/p7cnH3k9/UfUUAYFuttexqL1Qm44W6j4Un0b0P1pbnQb22X92BJH94Ff8KmuNLn0hjc2Z82A8SQyryB6Ovdf9r+Vb2hyJPGV05TIFB87TZm+dfUxMev+6aAOFa3JbaVKuP4TwaiMTL616nJ4e0/WImlgUPjhon+WSNvQ+hz+FYN34YeCUrLE00I/iB2yqP8Ae6H8ePcUAUfD/ihbfZbaoX8teFnUZK+zDuPeu2hhS6jE9lPHPGe8bA5/CuIuPCVwFMlkfPQclGG2RR7r3+ozWfp73Ol3SyCee1BO0yRDcM+69D9OtAHoI08QTGaAG3mHdDwfqP8AJFXNPWe3lMti0QMhzLbSHash7sp7N79+471BpmqahLBHJcWkGowEDbcWDjIHujYIP0NakBsLs4QsknUpIrRvz7ED+tAGkt2dn72J4/fGR+lPWVXwVYH6HpVNFuLfhJPNQfwv1H408zgkF0ZDnjeP60ASSJI7rmdlj9IwAT+NRqkNnE7LGFHVsZJY+/c1OJIfKOSwmzwM8Y96hMgAHXOOvrQByOv+I7xgYdOgeNW4MjgKT+B5H1NcWmmXl5PghSzHkl8k/wAzXrbqkh+ZVYE8ZUc01EjQEhFX12AA0AcZp3hpdJje+unLPGhYcYxx2rgWfexY4GTmvWvE05j0a7bIz5THg456c15CTg0AKOPrS5x7U0nNJnigBD1ptKetJQAuR0P50bfQg0lJQAv0o+macPkXP8TdPYUygAooooAKKKKACijpRQAUtJRQAoNPVip4qOloA0Le8eF1eNirKcgg8iuy0XxfyI7qQRP/AM9P4W+voa8/Vtp4qVZRx2+tAHtEGtLIFLqGDdHToRV6O/glz+8VQeMPxXi9nqt1Zc287IOu0HIP4VtW/i6QACeBT6tGcfoaAPSmtomydomhbgx/eK+uPb2rOufCtnK4eMvG4P7uaNsSRfj/ABD0B5HrXNW/iuzZSGkkjye69PyzV+DxPbNgJfKM+rbf50AbCi5t3Q6py0fypqMC449JV9PfkfSthAJYR5wickAhk6MPUen51zsWryMpMc2/0OQQalh1ZoVwsUYUnO3G3Hr0oA1ZLCLIMTFH528A/wCf51BJZw3Bb7bbRsSMeanIb/eHr9c1ANb6BkXPA4bn+VOGtRH7yEYHUEUAVk8OrZStcaVcvZsSCyAbon/3lz+oxWlFdzKQl7b+Ww/5aRtvjJ9j1H0I/E1CNUt3z87D3P8A9aj+0YCvyzJz6nFAF4vjknPpTWlHOAcYzjtVEXisoIkGMeopklwd+Qck8Z65oAuvKF9AuKga4yxPG3PT0qk83y5JHHBBNVmvAVDE9eQM+/SgDS+1gE5PJ7ntSG5Abr65rHOo7nIGBjtTBebxnC8DufagBnie8D6TdLwd0Z5xXmTHiu21643WkwVhyhzg+oriD0oAM0oNJQDj0NACkc8daQgjqKCxPWkzQAUfjRQDQArkE5zk9zim0UUAFFFFABRRRQAUUUUAFFFLQAUUUUAHGfajNFJQA7eR04qRZ8D5lVv0qIdeaSgCfzVI6EY96f5iHpJ+YIqtniigC0rsp+Rx6ZVsVZTUb2IfJcTAD/aJFZhpQxAyCaANyLxJfxABmjkHo6/4Yq1H4qkCgS2wJHdXI/Q1zfmuerEgetKsxHVVNAHWp4otmXBjnU++CD+tSjxDZlh++Kn/AGlIrjjKveP8moMikcbh+tAHbDVYZG+SeJt3HDj+VPkvSwzGWK9yD/hXDZB75/CgNtP3iv0FAHZtqMqDaXYfU81G+qOpx5hJPUY61yguZVxtnfjpyeKcbyQjmXd9VoA6Mamy8NhhjODQNTCAgAEfWuaN25/u/lSG8cjBxQBsXl6ro68lWBzWB2609p3fhjwKjP1oAM0UdKKADNJS0lAC9DQcUlOCg9SB9aAG0UtJQAUUUUAFKME4pKOpoAPpRSkYPFJQAqjJxkD60ZyMUlLxigAooooAKSlpKAFxxSU4BcjJI9xQwAYhTkZ4NACDGeaSlpKAClXrg9DxSUtAARzgUlObk59aSgBKWigjFACU7cR0pKOhoAXcO4/KnbVOcNj60welK3FAAVIJ749KbS0d6ADGc+1FAODRmgBWyGIPUUlHH1ooASilPSkoAX+Hpz60E88nNBGKUDPcCgBtFFFABRQKVhg8egoASiijtQAZ4xRRQKAClpAOKKAFFFJS0AGOKSlFJQAtJRS0AJRRR2oAWkpe1JQA4c8H8KTpSU88xg9wcUANzmikooAXpSUdqVeWA96ACkpW4cgeppKAFowf60UZ60AL1OWPJ70nGKCxOKTvQAuM0lFFACkfhSnG3AHXvSUCgBKWkPWigD//2Q==",
@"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"};
static NSInteger gMenuTab;
static NSInteger ArtSel(void) { id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"nd.art"]; return v ? [v integerValue] : 1; }   // 0 = tắt, 1..3 = ảnh
static UIImage *ArtImg(BOOL banner) {
    NSInteger sel = ArtSel(); if (sel < 1 || sel > 4) return nil; NSInteger a = sel == 1 ? (((gMenuTab % 3) + 3) % 3) + 1 : sel - 1;
    static NSMutableDictionary *cache; if (!cache) cache = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%d-%ld", banner ? 1 : 0, (long)a]; UIImage *im = cache[key];
    if (!im) { NSData *d = [[NSData alloc] initWithBase64EncodedString:(banner ? kArtBan : kArtBg)[a - 1] options:NSDataBase64DecodingIgnoreUnknownCharacters]; im = d ? [UIImage imageWithData:d] : nil; if (im) cache[key] = im; }
    return im;
}
static UIImage *HeadArt(void) { return ArtImg(YES); }
static NSString *const kRowArt[6] = {
@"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",
@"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",
@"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",
@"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",
@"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",
@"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"};
static UIImage *RowArt(NSInteger i) {
    static NSMutableDictionary *cache; if (!cache) cache = [NSMutableDictionary dictionary];
    NSInteger k = ((i % 6) + 6) % 6; UIImage *im = cache[@(k)];
    if (!im) { NSData *d = [[NSData alloc] initWithBase64EncodedString:kRowArt[k] options:NSDataBase64DecodingIgnoreUnknownCharacters]; im = d ? [UIImage imageWithData:d] : nil; if (im) cache[@(k)] = im; }
    return im;
}
static __weak UIImageView *gArtIV, *gBgIV; static __weak UIView *gTiltView; static CMMotionManager *gMM;
static void NDTiltStop(void) { [gMM stopDeviceMotionUpdates]; }
static void NDTiltStart(void) {
    if (!gMM) gMM = [CMMotionManager new]; if (!gMM.deviceMotionAvailable) return;
    gMM.deviceMotionUpdateInterval = 1.0 / 30; __block BOOL got = NO; __block double r0 = 0, p0 = 0, bx = 0, by = 0;
    [gMM startDeviceMotionUpdatesToQueue:[NSOperationQueue mainQueue] withHandler:^(CMDeviceMotion *m, NSError *e) {
        if (!m) return; if (!got) { got = YES; r0 = m.attitude.roll; p0 = m.attitude.pitch; }
        double tx = MAX(-0.6, MIN(0.6, m.attitude.roll - r0)), ty = MAX(-0.6, MIN(0.6, m.attitude.pitch - p0));
        bx += (tx - bx) * 0.12; by += (ty - by) * 0.12;
        gArtIV.transform = CGAffineTransformMakeTranslation(bx * 16, by * 12); gBgIV.transform = CGAffineTransformMakeTranslation(-bx * 12, -by * 12);
        CATransform3D t = CATransform3DIdentity; t.m34 = -1.0 / 800; t = CATransform3DRotate(t, by * 0.10, 1, 0, 0); t = CATransform3DRotate(t, -bx * 0.10, 0, 1, 0);
        gTiltView.layer.transform = t;
    }];
}

static NSString *NDHdrBase(void) { NSString *d = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject; return [d stringByAppendingPathComponent:@"ngduong_head"]; }
static NSString *NDHdrFile(void) { NSString *e = [[NSUserDefaults standardUserDefaults] stringForKey:@"nd.hdr.ext"]; if (!e.length) return nil; NSString *p = [NDHdrBase() stringByAppendingPathExtension:e]; return [[NSFileManager defaultManager] fileExistsAtPath:p] ? p : nil; }
static BOOL HeadHas(void) { return ArtSel() == 5 ? (NDHdrFile() != nil) : (HeadArt() != nil); }
static CGFloat HdrAlpha(void) { id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"nd.hdr.alpha"]; return v ? MAX(0.3, MIN(1.0, [v doubleValue])) : 0.82; }
static AVQueuePlayer *gHdrPlayer; static AVPlayerLooper *gHdrLooper; static NSString *gGifP; static UIImage *gGifI;
static void NDHdrStop(void) { [gHdrPlayer pause]; gHdrLooper = nil; gHdrPlayer = nil; }
static UIImage *NDGifImage(NSString *path) {
    if ([gGifP isEqualToString:path] && gGifI) return gGifI;
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL); if (!src) return nil;
    size_t n = CGImageSourceGetCount(src), step = n > 60 ? (n + 59) / 60 : 1; NSMutableArray *fr = [NSMutableArray array]; double tot = 0;
    NSDictionary *topt = @{(id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceCreateThumbnailWithTransform: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @720};
    for (size_t i = 0; i < n; i += step) {
        CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, i, (__bridge CFDictionaryRef)topt); if (!cg) continue;
        [fr addObject:[UIImage imageWithCGImage:cg]]; CGImageRelease(cg);
        NSDictionary *pr = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(src, i, NULL); NSDictionary *g = pr[(id)kCGImagePropertyGIFDictionary];
        double dl = [g[(id)kCGImagePropertyGIFUnclampedDelayTime] doubleValue]; if (dl < 0.011) dl = [g[(id)kCGImagePropertyGIFDelayTime] doubleValue]; if (dl < 0.011) dl = 0.1; tot += dl * step;
    }
    CFRelease(src); if (!fr.count) return nil;
    UIImage *im = fr.count > 1 ? [UIImage animatedImageWithImages:fr duration:MAX(tot, 0.2)] : fr[0]; gGifP = path; gGifI = im; return im;
}
static UIView *NDHeaderMedia(CGRect r) {
    UIView *c = [[UIView alloc] initWithFrame:r]; c.clipsToBounds = YES; NDHdrStop();
    if (ArtSel() == 5) {
        NSString *p = NDHdrFile(); NSString *kind = [[NSUserDefaults standardUserDefaults] stringForKey:@"nd.hdr.kind"];
        if (p && [kind isEqualToString:@"vid"]) {
            AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:[AVAsset assetWithURL:[NSURL fileURLWithPath:p]]];
            gHdrPlayer = [AVQueuePlayer new]; gHdrPlayer.muted = YES; gHdrLooper = [AVPlayerLooper playerLooperWithPlayer:gHdrPlayer templateItem:it];
            AVPlayerLayer *pl = [AVPlayerLayer playerLayerWithPlayer:gHdrPlayer]; pl.videoGravity = AVLayerVideoGravityResizeAspectFill; pl.frame = c.bounds; [c.layer addSublayer:pl]; [gHdrPlayer play];
        } else if (p) {
            UIImage *im = [kind isEqualToString:@"gif"] ? NDGifImage(p) : [UIImage imageWithContentsOfFile:p];
            UIImageView *iv = [[UIImageView alloc] initWithImage:im]; iv.frame = c.bounds; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; [c addSubview:iv];
        }
    } else {
        UIImageView *iv = [[UIImageView alloc] initWithImage:HeadArt()]; iv.frame = c.bounds; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; [c addSubview:iv]; gArtIV = iv;
    }
    return c;
}
static UIView *HBgView(CGSize sz) {
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, sz.width, sz.height)]; h.userInteractionEnabled = NO;
    h.backgroundColor = [UIColor colorWithRed:0.04 green:0.04 blue:0.05 alpha:0.98];
    CAGradientLayer *g1 = [CAGradientLayer layer]; g1.frame = h.bounds; g1.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.10].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.0].CGColor]; g1.startPoint = CGPointMake(0.9, 0); g1.endPoint = CGPointMake(0.3, 0.45); [h.layer addSublayer:g1];
    UILabel *st = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, 20, 20)]; st.text = @"✦"; st.textColor = [UIColor colorWithWhite:1 alpha:0.7]; st.font = [UIFont systemFontOfSize:14]; [h addSubview:st];
    return h;
}
static UIBezierPath *HStarPath(CGPoint c, CGFloat r) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    for (int i = 0; i < 10; i++) { double a = -M_PI / 2 + i * M_PI / 5, rr = (i % 2) ? r * 0.45 : r; CGPoint q = CGPointMake(c.x + cos(a) * rr, c.y + sin(a) * rr); if (!i) [p moveToPoint:q]; else [p addLineToPoint:q]; }
    [p closePath]; return p;
}
// Biểu tượng tĩnh: vòng mảnh + ngôi sao viền mảnh, không phát sáng, không chuyển động
static UIView *HoloStar(CGFloat S, BOOL glass) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.userInteractionEnabled = NO;
    if (glass) { v.backgroundColor = [UIColor colorWithWhite:0.09 alpha:0.96]; }
    v.layer.cornerRadius = S / 2; v.layer.borderWidth = 0.7; v.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.28].CGColor;
    CAShapeLayer *st = [CAShapeLayer layer]; st.frame = v.bounds; st.path = HStarPath(CGPointMake(S / 2, S / 2 + S * 0.01), S * 0.27).CGPath;
    st.fillColor = nil; st.strokeColor = [UIColor colorWithWhite:1 alpha:0.9].CGColor; st.lineWidth = MAX(1.0, S * 0.028); st.lineJoin = kCALineJoinRound; [v.layer addSublayer:st];
    return v;
}

static UIView *gPanel; static NSArray *(^gPanelBuild)(void); static NSString *gPanelTitle, *gPanelSub; static void (^gPanelCancel)(void);
static NSMutableArray *gPanelItems; static id gKbObs;
static void NDPanelRender(BOOL anim, CGFloat keepOff);
static void NDPanelClose(void (^then)(void));
static void NDPanelRefresh(void) { if (!gPanel) return; UIScrollView *sc = (UIScrollView *)[gPanel viewWithTag:0x4E53]; NDPanelRender(NO, sc ? sc.contentOffset.y : 0); }
static void NDPanelOpen(NSString *title, NSString *sub, NSArray *(^build)(void)) {
    if (gPanel) { [gPanel removeFromSuperview]; gPanel = nil; }
    gPanelTitle = title; gPanelSub = sub; gPanelBuild = [build copy]; gPanelCancel = nil; NDPanelRender(YES, 0);
}
@interface NDPanelH : NSObject @end
@implementation NDPanelH
+ (void)tap:(UIControl *)b {
    NSInteger i = b.tag - 0x6000; if (i < 0 || i >= (NSInteger)gPanelItems.count) return;
    NSDictionary *it = gPanelItems[i]; void (^a)(void) = it[@"a"]; Tap();
    if ([it[@"keep"] boolValue]) { if (a) a(); NDPanelRefresh(); } else NDPanelClose(^{ if (a) After(0.12, a); });
}
+ (void)dim:(id)g { void (^c)(void) = gPanelCancel; NDPanelClose(^{ if (c) c(); }); }
@end
static void NDPanelClose(void (^then)(void)) {
    UIView *r = gPanel; if (!r) { if (then) then(); return; }
    gPanel = nil; gPanelBuild = nil; [r endEditing:YES]; NDTiltStop(); NDHdrStop();
    if (gKbObs) { [[NSNotificationCenter defaultCenter] removeObserver:gKbObs]; gKbObs = nil; }
    UIView *sh = [r viewWithTag:0x4E52], *dm = [r viewWithTag:0x4E51];
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ sh.transform = CGAffineTransformMakeScale(0.92, 0.92); sh.alpha = 0; dm.alpha = 0; } completion:^(BOOL f) { [r removeFromSuperview]; if (then) then(); }];
}
static void NDPanelRender(BOOL anim, CGFloat keepOff) {
    UIWindow *w = KeyWindow(); if (!w || !gPanelBuild) return;
    NDTiltStop(); NDHdrStop(); gArtIV = nil; gBgIV = nil; gTiltView = nil;
    if (gPanel) { [gPanel removeFromSuperview]; gPanel = nil; }
    if (gKbObs) { [[NSNotificationCenter defaultCenter] removeObserver:gKbObs]; gKbObs = nil; }
    UIColor *wh = [UIColor colorWithWhite:1 alpha:0.94], *gr = [UIColor colorWithWhite:1 alpha:0.46], *hl = [UIColor colorWithWhite:1 alpha:0.10];
    CGFloat W0 = w.bounds.size.width, H0 = w.bounds.size.height, safeT = w.safeAreaInsets.top + 12, safeB = w.safeAreaInsets.bottom + 12;
    CGFloat PW = MIN(W0 - 40, 360), PX = (W0 - PW) / 2, IN = 16, CW = PW - 2 * IN; BOOL isMainP = [(gPanelTitle ?: NDNAME) isEqualToString:NDNAME] && HeadHas(); CGFloat HH = isMainP ? 158 : 70, artH = 112;
    gPanelItems = [NSMutableArray array];
    UIView *root = [[UIView alloc] initWithFrame:w.bounds]; root.tag = 0x4E50; root.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    UIView *dim = [[UIView alloc] initWithFrame:root.bounds]; dim.tag = 0x4E51; dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5]; dim.alpha = anim ? 0 : 1;
    [dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:[NDPanelH class] action:@selector(dim:)]]; [root addSubview:dim];
    UIView *ct = [[UIView alloc] initWithFrame:CGRectMake(0, 0, PW, 10)]; CGFloat y = 4; int tileN = 0;
    for (NSDictionary *sec in gPanelBuild()) {
        for (NSDictionary *it in sec[@"items"]) {
            NSString *k = it[@"k"]; NSInteger idx = (NSInteger)gPanelItems.count;
            if ([k isEqualToString:@"tabbar"]) {   // thanh tab: Menu / Công cụ / Cài đặt / Khác
                NSArray *lb = it[@"labels"], *ac = it[@"acts"]; NSInteger sel = [it[@"sel"] integerValue];
                UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(IN, y + 2, CW, 40)]; bar.layer.cornerRadius = 20; bar.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07]; bar.layer.borderWidth = 0.5; bar.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.16].CGColor;
                CGFloat tw2 = (CW - 8) / lb.count;
                for (NSUInteger q = 0; q < lb.count; q++) {
                    NSInteger ix = (NSInteger)gPanelItems.count; [gPanelItems addObject:@{@"a": ac[q], @"keep": @YES}];
                    UIButton *tb = [UIButton buttonWithType:UIButtonTypeCustom]; tb.frame = CGRectMake(4 + q * tw2, 4, tw2, 32); tb.tag = 0x6000 + ix; tb.layer.cornerRadius = 16;
                    if ((NSInteger)q == sel) tb.backgroundColor = [UIColor colorWithWhite:1 alpha:0.18];
                    UILabel *tl2 = HLbl(lb[q], HF(12.5, (NSInteger)q == sel ? UIFontWeightBold : UIFontWeightMedium), [UIColor colorWithWhite:1 alpha:(NSInteger)q == sel ? 0.96 : 0.55], 0.1, NSTextAlignmentCenter, tb.bounds); tl2.userInteractionEnabled = NO; tl2.adjustsFontSizeToFitWidth = YES; tl2.minimumScaleFactor = 0.7; [tb addSubview:tl2];
                    [tb addTarget:[NDPanelH class] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside]; [bar addSubview:tb];
                }
                [ct addSubview:bar]; y += 52;
            } else if ([k isEqualToString:@"tile"]) {   // hàng chức năng gọn: tên + mô tả nhỏ + mũi tên, ngăn bằng đường kẻ mảnh
                CGFloat RH = 58; NSString *desc = it[@"d"];
                UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(0, y, PW, RH); b.tag = 0x6000 + idx; [gPanelItems addObject:it];
                UILabel *tl = HLbl(it[@"t"], HF(16, UIFontWeightMedium), wh, 0.1, NSTextAlignmentLeft, CGRectMake(IN + 4, desc.length ? 10 : 0, PW - 70, desc.length ? 22 : RH)); tl.userInteractionEnabled = NO; [b addSubview:tl];
                if (desc.length) { UILabel *dl = HLbl(desc, HF(12, UIFontWeightRegular), gr, 0.1, NSTextAlignmentLeft, CGRectMake(IN + 4, 32, PW - 70, 16)); dl.userInteractionEnabled = NO; [b addSubview:dl]; }
                UIImageSymbolConfiguration *cc = [UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightMedium];
                UIImageView *cv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:cc]]; cv.tintColor = [UIColor colorWithWhite:1 alpha:0.3]; cv.contentMode = UIViewContentModeCenter; cv.frame = CGRectMake(PW - IN - 20, 0, 20, RH); cv.userInteractionEnabled = NO; [b addSubview:cv];
                UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(IN + 4, RH - 0.5, PW - 2 * IN - 4, 0.5)]; ln.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08]; ln.userInteractionEnabled = NO; [b addSubview:ln];
                [b addTarget:[NDPanelH class] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside]; [ct addSubview:b]; y += RH;
            } else if ([k isEqualToString:@"view"]) {   // khối giao diện tự vẽ (ví dụ sóng âm)
                UIView *vv = it[@"v"]; CGFloat vh = [it[@"h"] doubleValue]; [vv removeFromSuperview]; vv.frame = CGRectMake(IN, y + 2, CW, vh); [ct addSubview:vv]; y += vh + 10;
            } else if ([k isEqualToString:@"text"]) {
                UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(IN + 4, y + 4, CW - 8, 10)]; l.numberOfLines = 0;
                NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.alignment = NSTextAlignmentCenter; ps.lineSpacing = 3;
                l.attributedText = [[NSAttributedString alloc] initWithString:it[@"t"] attributes:@{NSFontAttributeName: HF(14, UIFontWeightRegular), NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.72], NSParagraphStyleAttributeName: ps}];
                CGSize s2 = [l sizeThatFits:CGSizeMake(CW - 8, 2000)]; l.frame = CGRectMake(IN + 4, y + 4, CW - 8, s2.height); [ct addSubview:l]; y += s2.height + 18;
            } else if ([k isEqualToString:@"field"]) {
                UITextField *tf = it[@"v"]; [tf removeFromSuperview]; tf.frame = CGRectMake(IN, y + 2, CW, 44); tf.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
                tf.textColor = wh; tf.tintColor = wh; tf.font = HF(16, UIFontWeightRegular); tf.textAlignment = NSTextAlignmentCenter; tf.layer.cornerRadius = 12; tf.layer.borderWidth = 0.5; tf.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.18].CGColor;
                tf.keyboardAppearance = UIKeyboardAppearanceDark; tf.borderStyle = UITextBorderStyleNone; tf.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
                if (tf.placeholder.length) tf.attributedPlaceholder = [[NSAttributedString alloc] initWithString:tf.placeholder attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.3], NSFontAttributeName: HF(15, UIFontWeightRegular)}];
                [ct addSubview:tf]; y += 54;
            } else {   // nút: chính = nền trắng chữ đen, thường = nền xám mờ, hủy = chỉ chữ xám
                int st2 = [it[@"st"] intValue]; CGFloat RH = st2 == 3 ? 36 : 46;
                UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.frame = CGRectMake(IN, y + 4, CW, RH); b.layer.cornerRadius = 12; [gPanelItems addObject:it]; b.tag = 0x6000 + idx;
                UIColor *tcol = wh;
                if (st2 == 2) { b.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1]; tcol = [UIColor colorWithWhite:0.05 alpha:1]; }
                else if (st2 == 3) { tcol = gr; }
                else { b.backgroundColor = hl; if (st2 == 1) tcol = [UIColor colorWithRed:1 green:0.5 blue:0.5 alpha:1]; }
                UILabel *tt = HLbl(it[@"t"], HF(15, UIFontWeightMedium), tcol, 0.2, NSTextAlignmentCenter, CGRectMake(14, 0, CW - 28, RH)); tt.userInteractionEnabled = NO; tt.adjustsFontSizeToFitWidth = YES; tt.minimumScaleFactor = 0.7; [b addSubview:tt];
                if ([it[@"chk"] boolValue]) { UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightMedium]; UIImageView *ck = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark" withConfiguration:sc]]; ck.tintColor = tcol; ck.frame = CGRectMake(CW - 40, (RH - 22) / 2, 24, 22); ck.contentMode = UIViewContentModeScaleAspectFit; [b addSubview:ck]; }
                [b addTarget:[NDPanelH class] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside]; [ct addSubview:b]; y += RH + 8;
            }
        }
        y += 6;
    }
    CGFloat contentH = y + 4; ct.frame = CGRectMake(0, 0, PW, contentH);
    CGFloat maxCH = H0 - safeT - safeB - HH - 70; CGFloat CHs = MIN(contentH, maxCH), CH = HH + CHs + 34;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(PX, (H0 - CH) / 2 - 8, PW, CH)]; card.tag = 0x4E52; card.layer.cornerRadius = 26;
    card.layer.shadowColor = UIColor.blackColor.CGColor; card.layer.shadowOpacity = 0.5; card.layer.shadowRadius = 30; card.layer.shadowOffset = CGSizeMake(0, 10);
    UIView *cl = [[UIView alloc] initWithFrame:card.bounds]; cl.layer.cornerRadius = 26; cl.clipsToBounds = YES; cl.layer.borderWidth = 0.5; cl.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.14].CGColor; [card addSubview:cl];
    [cl addSubview:HBgView(card.bounds.size)];
    if (isMainP) {   // ảnh nhân vật ở đầu thẻ, mờ dần xuống dưới
        UIView *av = [[UIView alloc] initWithFrame:CGRectMake(0, 0, PW, artH)]; av.clipsToBounds = YES; av.alpha = HdrAlpha();
        [av addSubview:NDHeaderMedia(CGRectInset(av.bounds, -16, -12))];
        CAGradientLayer *mk = [CAGradientLayer layer]; mk.frame = av.bounds; mk.colors = @[(id)[UIColor colorWithWhite:0 alpha:1].CGColor, (id)[UIColor colorWithWhite:0 alpha:1].CGColor, (id)[UIColor colorWithWhite:0 alpha:0].CGColor]; mk.locations = @[@0, @0.45, @1]; av.layer.mask = mk; [cl addSubview:av];
    }
    { NSString *tt0 = gPanelTitle ?: NDNAME; BOOL isMain = [tt0 isEqualToString:NDNAME]; UIFont *gf = [UIFont fontWithName:@"Georgia-Italic" size:isMain ? 22 : 19] ?: HF(19, UIFontWeightSemibold);
      UILabel *hl2 = HLbl(tt0, gf, wh, 0.8, NSTextAlignmentCenter, CGRectMake(40, isMainP ? 98 : 20, PW - 80, 26)); hl2.adjustsFontSizeToFitWidth = YES; hl2.minimumScaleFactor = 0.7; [cl addSubview:hl2]; }
    if (gPanelSub.length) [cl addSubview:HLbl(gPanelSub, HF(10.5, UIFontWeightMedium), [UIColor colorWithWhite:1 alpha:0.38], 1.2, NSTextAlignmentCenter, CGRectMake(16, isMainP ? 127 : 47, PW - 32, 14))];
    UIView *hr = [[UIView alloc] initWithFrame:CGRectMake(IN + 4, HH - 8, PW - 2 * IN - 8, 0.5)]; hr.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1]; [cl addSubview:hr];
    [cl addSubview:HLbl(@"✦  CRE · ZYPAIN  ✦", HF(10, UIFontWeightMedium), [UIColor colorWithWhite:1 alpha:0.28], 2.0, NSTextAlignmentCenter, CGRectMake(0, CH - 26, PW, 14))];
    UIButton *xb = [UIButton buttonWithType:UIButtonTypeCustom]; xb.frame = CGRectMake(PW - 44, 12, 36, 36);
    UIImageSymbolConfiguration *xc = [UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightMedium]; [xb setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:xc] forState:UIControlStateNormal]; xb.tintColor = [UIColor colorWithWhite:1 alpha:0.4];
    [xb addTarget:[NDPanelH class] action:@selector(dim:) forControlEvents:UIControlEventTouchUpInside]; [cl addSubview:xb];
    UIScrollView *sc = [[UIScrollView alloc] initWithFrame:CGRectMake(0, HH, PW, CHs)]; sc.tag = 0x4E53; sc.showsVerticalScrollIndicator = NO; sc.alwaysBounceVertical = NO; sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    sc.contentSize = CGSizeMake(PW, contentH); [sc addSubview:ct]; [cl addSubview:sc];
    sc.contentOffset = CGPointMake(0, MIN(keepOff, MAX(0, contentH - CHs)));
    [root addSubview:card]; [w addSubview:root]; gPanel = root; gTiltView = cl;
    __weak UIView *wc = card; CGFloat baseY = card.frame.origin.y;
    gKbObs = [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillChangeFrameNotification object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
        UIView *c = wc; if (!c) return; CGRect kf = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue]; CGFloat want = 0;
        if (kf.origin.y < H0 - 1) { want = MIN(0, kf.origin.y - 12 - (baseY + c.bounds.size.height)); if (baseY + want < safeT) want = safeT - baseY; }
        [UIView animateWithDuration:0.25 animations:^{ c.transform = CGAffineTransformMakeTranslation(0, want); }];
    }];
    if (anim) {
        card.alpha = 0; card.transform = CGAffineTransformMakeScale(0.96, 0.96);
        [UIView animateWithDuration:0.24 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{ card.alpha = 1; card.transform = CGAffineTransformIdentity; dim.alpha = 1; } completion:nil];
    }
}
// Mọi hộp thoại của tool đều hiện bằng menu này
static void NDSheetFromAlert(UIAlertController *ac) {
    NSString *title = ac.title ?: NDNAME, *msg = ac.message; NSArray *acts = ac.actions, *tfs = ac.textFields;
    UIAlertAction *cancel = nil; for (UIAlertAction *a in acts) if (a.style == UIAlertActionStyleCancel) cancel = a;
    NSMutableArray *own = [NSMutableArray array];
    for (UITextField *src in tfs) {
        UITextField *t = [UITextField new]; t.translatesAutoresizingMaskIntoConstraints = YES; t.text = src.text; t.placeholder = src.placeholder; t.keyboardType = src.keyboardType; t.secureTextEntry = src.secureTextEntry;
        t.autocapitalizationType = src.autocapitalizationType; t.autocorrectionType = src.autocorrectionType; t.clearButtonMode = UITextFieldViewModeWhileEditing; t.returnKeyType = UIReturnKeyDone;
        [own addObject:t];
    }
    void (^run)(UIAlertAction *) = ^(UIAlertAction *a) {
        for (NSUInteger i = 0; i < tfs.count && i < own.count; i++) ((UITextField *)tfs[i]).text = ((UITextField *)own[i]).text;
        void (^h)(UIAlertAction *) = nil; @try { h = [a valueForKey:@"handler"]; } @catch (NSException *e) {} if (h) h(a);
    };
    NDPanelOpen(title, @"", ^NSArray *{
        NSMutableArray *items = [NSMutableArray array];
        if (msg.length) [items addObject:@{@"k": @"text", @"t": msg}];
        for (UITextField *tf in own) [items addObject:@{@"k": @"field", @"v": tf}];
        BOOL first = YES;
        for (UIAlertAction *a in acts) {
            if (a == cancel) continue; UIAlertAction *aa = a; UIAlertController *keep = ac;
            int st = a.style == UIAlertActionStyleDestructive ? 1 : ((first && acts.count <= 3) ? 2 : 0); first = NO;
            [items addObject:@{@"k": @"row", @"t": a.title ?: @"OK", @"st": @(st), @"a": [^{ (void)keep; run(aa); } copy]}];
        }
        if (cancel) { UIAlertAction *ca = cancel; UIAlertController *keep = ac; [items addObject:@{@"k": @"row", @"t": cancel.title ?: @"Đóng", @"st": @3, @"a": [^{ (void)keep; run(ca); } copy]}]; }
        return @[@{@"items": items}];
    });
    if (cancel) { UIAlertAction *ca = cancel; gPanelCancel = [^{ run(ca); } copy]; }
    if (own.count) After(0.45, ^{ [own.firstObject becomeFirstResponder]; });
}
static NSDictionary *NDT(NSString *sym, NSString *t, NSString *d, void (^a)(void)) { return @{@"k": @"tile", @"i": sym ?: @"circle", @"t": t ?: @"", @"d": d ?: @"", @"a": [a copy] ?: [^{} copy]}; }
static NSDictionary *NDR(NSString *t, int st, BOOL chk, BOOL keep, void (^a)(void)) { return @{@"k": @"row", @"t": t ?: @"", @"st": @(st), @"chk": @(chk), @"keep": @(keep), @"a": [a copy] ?: [^{} copy]}; }
static void NDSceneDelayMenu(void) {
    NDPanelOpen(@"Delay đổi Scene", @"THỜI GIAN CHỜ TRƯỚC KHI CHUYỂN SANG SCENE KẾ", ^NSArray *{
        NSMutableArray *rows = [NSMutableArray array]; double cur = SceneGap(); static const double vals[7] = {0, 0.1, 0.3, 0.5, 1.0, 2.0, 3.0};
        for (int k = 0; k < 7; k++) { double v = vals[k]; [rows addObject:NDR(v < 0.001 ? @"Không chờ" : [NSString stringWithFormat:@"%.1f giây", v], 0, fabs(v - cur) < 0.001, YES, ^{ [[NSUserDefaults standardUserDefaults] setDouble:v forKey:@"nd.scenedelay"]; })]; }
        [rows addObject:NDR(@"Xong", 2, NO, NO, ^{})];
        return @[@{@"items": rows}];
    });
}
static void NDDelayMenu(void) {
    NDPanelOpen(@"Delay", @"THẤP = NHANH · CAO = CHẬM NHƯ NGƯỜI", ^NSArray *{
        NSMutableArray *rows = [NSMutableArray array]; double cur = StepGap(); double vals[] = {0.01, 0.03, 0.05, 0.1, 0.2, 0.3, 0.5, 1.0};
        for (int k = 0; k < 8; k++) { double v = vals[k]; [rows addObject:NDR([NSString stringWithFormat:@"%.2f giây", v], 0, fabs(v - cur) < 0.001, YES, ^{ [[NSUserDefaults standardUserDefaults] setDouble:v forKey:@"nd.delay"]; })]; }
        [rows addObject:NDR(@"Xong", 2, NO, NO, ^{})];
        return @[@{@"items": rows}];
    });
}

#pragma mark - Âm click: nhập file, cắt, độ dài
static void NDNote(NSString *msg) { NDPanelOpen(NDNAME, @"", ^NSArray *{ return @[@{@"items": @[@{@"k": @"text", @"t": msg}, NDR(@"Xong", 2, NO, NO, ^{})]}]; }); }
static AVAudioPlayer *gPrevP; static id gSndDel;
static void NDWaveLoad(AVURLAsset *as, double dur, void (^done)(NSArray *)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *pk = [NSMutableArray array]; for (int i = 0; i < 64; i++) [pk addObject:@0.08];
        @try {
            AVAssetTrack *tr = [as tracksWithMediaType:AVMediaTypeAudio].firstObject;
            if (tr) {
                NSError *er = nil; AVAssetReader *rd = [AVAssetReader assetReaderWithAsset:as error:&er];
                NSDictionary *st = @{AVFormatIDKey: @(kAudioFormatLinearPCM), AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsBigEndianKey: @NO, AVNumberOfChannelsKey: @1, AVSampleRateKey: @8000};
                AVAssetReaderTrackOutput *out = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:tr outputSettings:st];
                if (rd && [rd canAddOutput:out]) {
                    [rd addOutput:out]; [rd startReading];
                    long long total = (long long)(MIN(dur, 120) * 8000), idx = 0; float mx = 0.001f; float peaks[64]; memset(peaks, 0, sizeof(peaks));
                    CMSampleBufferRef sb;
                    while ((sb = [out copyNextSampleBuffer])) {
                        CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sb); size_t len = 0; char *p = NULL;
                        if (bb && CMBlockBufferGetDataPointer(bb, 0, NULL, &len, &p) == kCMBlockBufferNoErr && p) {
                            int16_t *sm = (int16_t *)p; size_t n = len / 2;
                            for (size_t k = 0; k < n; k++, idx++) { int b = (int)MIN((long long)63, idx * 64 / MAX(total, (long long)1)); float v = fabsf(sm[k] / 32768.0f); if (v > peaks[b]) peaks[b] = v; if (v > mx) mx = v; }
                        }
                        CFRelease(sb);
                    }
                    for (int i = 0; i < 64; i++) pk[i] = @(MAX(0.08f, peaks[i] / mx));
                }
            }
        } @catch (NSException *e) {}
        dispatch_async(dispatch_get_main_queue(), ^{ done(pk); });
    });
}
static void NDSoundTrim(NSURL *src) {
    AVURLAsset *as = [AVURLAsset URLAssetWithURL:src options:nil];
    double dur = CMTimeGetSeconds(as.duration);
    if (!(dur > 0.05)) { NDNote(@"Không đọc được file âm thanh"); return; }
    __block double start = 0, len = MIN(0.5, dur); __block NSArray *peaks = nil;
    CGFloat cw = MIN(KeyWindow().bounds.size.width - 40, 360) - 32;
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cw, 128)];
    UIView *wf = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cw, 72)]; wf.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05]; wf.layer.cornerRadius = 12; wf.clipsToBounds = YES; [box addSubview:wf];
    NSMutableArray *bars = [NSMutableArray array];
    for (int i = 0; i < 64; i++) { CALayer *l = [CALayer layer]; [wf.layer addSublayer:l]; [bars addObject:l]; }
    UILabel *info = HLbl(@"", HF(12, UIFontWeightMedium), [UIColor colorWithWhite:1 alpha:0.6], 0.2, NSTextAlignmentCenter, CGRectMake(0, 78, cw, 16)); [box addSubview:info];
    UISlider *sl = [[UISlider alloc] initWithFrame:CGRectMake(0, 98, cw, 28)]; sl.minimumTrackTintColor = UIColor.whiteColor; sl.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.2]; sl.thumbTintColor = UIColor.whiteColor; sl.minimumValue = 0; [box addSubview:sl];
    void (^upd)(void) = ^{
        double mxs = MAX(dur - len, 0.0); sl.maximumValue = MAX(mxs, 0.001); if (start > mxs) start = mxs; sl.value = (float)start;
        CGFloat bw = cw / 64.0; double s0 = start / dur, s1 = (start + len) / dur;
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        for (int i = 0; i < 64; i++) {
            CALayer *l = bars[i]; double p = peaks ? [peaks[i] doubleValue] : 0.1; CGFloat hh = MAX(3, p * 62);
            l.frame = CGRectMake(i * bw + 1, (72 - hh) / 2, bw - 2, hh); l.cornerRadius = (bw - 2) / 2; double pos = (i + 0.5) / 64.0;
            l.backgroundColor = ((pos >= s0 && pos <= s1) ? [UIColor colorWithWhite:1 alpha:0.95] : [UIColor colorWithWhite:1 alpha:0.22]).CGColor;
        }
        [CATransaction commit];
        info.text = [NSString stringWithFormat:@"Từ %.2fs · dài %.2fs · tổng %.1fs", start, len, dur];
    };
    upd();
    __weak UISlider *wsl = sl;
    [sl addAction:[UIAction actionWithHandler:^(UIAction *a) { start = wsl.value; upd(); }] forControlEvents:UIControlEventValueChanged];
    NDWaveLoad(as, dur, ^(NSArray *pk) { peaks = pk; upd(); });
    NDPanelOpen(@"Cắt âm thanh", @"CHỌN ĐOẠN CLICK, TỐI ĐA 1 GIÂY", ^NSArray *{
        static const double opts[6] = {0.1, 0.2, 0.3, 0.5, 0.75, 1.0};
        return @[@{@"items": @[
            @{@"k": @"view", @"v": box, @"h": @128},
            NDR([NSString stringWithFormat:@"Độ dài: %.2f giây  (bấm để đổi)", len], 0, NO, YES, ^{ double nx = opts[0]; for (int q = 0; q < 6; q++) if (opts[q] > len + 0.001 && opts[q] <= dur + 0.001) { nx = opts[q]; break; } len = MIN(nx, dur); upd(); }),
            NDR(@"Nghe thử đoạn này", 0, NO, YES, ^{ NSError *er = nil; AVAudioPlayer *p = [[AVAudioPlayer alloc] initWithContentsOfURL:src error:&er]; if (!p) return; p.currentTime = start; [p play]; gPrevP = p; double ln = len; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ln * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (gPrevP == p) [p stop]; }); }),
            NDR(@"Lưu làm âm click", 2, NO, NO, ^{
                [gPrevP stop]; gPrevP = nil;
                AVAssetExportSession *ex = [[AVAssetExportSession alloc] initWithAsset:as presetName:AVAssetExportPresetAppleM4A];
                NSString *out = NDClickPath(); [[NSFileManager defaultManager] removeItemAtPath:out error:nil];
                ex.outputURL = [NSURL fileURLWithPath:out]; ex.outputFileType = AVFileTypeAppleM4A;
                ex.timeRange = CMTimeRangeMake(CMTimeMakeWithSeconds(start, 600), CMTimeMakeWithSeconds(MIN(len, 1.0), 600));
                [ex exportAsynchronouslyWithCompletionHandler:^{ dispatch_async(dispatch_get_main_queue(), ^{
                    if (ex.status == AVAssetExportSessionStatusCompleted) { NDClickReset(); [[NSUserDefaults standardUserDefaults] setInteger:2 forKey:@"nd.snd.mode"]; NDNote(@"Đã lưu âm click"); AudioServicesPlaySystemSound(1104); }
                    else { Log([NSString stringWithFormat:@"[âm] cắt lỗi: %@", ex.error]); NDNote(@"Không cắt được file này"); }
                }); }];
            }),
            NDR(@"Hủy", 3, NO, NO, ^{ [gPrevP stop]; gPrevP = nil; })]}];
    });
}
@interface NDSndPick : NSObject <UIDocumentPickerDelegate> @end
@implementation NDSndPick
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject; gSndDel = nil; if (!u) return;
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"snd_" stringByAppendingString:u.lastPathComponent]];
    BOOL sec = [u startAccessingSecurityScopedResource]; [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    [[NSFileManager defaultManager] copyItemAtURL:u toURL:[NSURL fileURLWithPath:tmp] error:nil]; if (sec) [u stopAccessingSecurityScopedResource];
    After(0.3, ^{ NDSoundTrim([NSURL fileURLWithPath:tmp]); });
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)c { gSndDel = nil; }
@end
static void NDSoundImport(void) {
    Class dc = NSClassFromString(@"UIDocumentPickerViewController"); if (!dc) return;
    SEL ini = NSSelectorFromString(@"initWithDocumentTypes:inMode:");
    id dp = ((id (*)(id, SEL, NSArray *, NSInteger))objc_msgSend)([dc alloc], ini, @[@"public.audio"], 0);
    if (!dp) { NDNote(@"Không mở được bộ chọn file"); return; }
    gSndDel = [NDSndPick new]; ((UIDocumentPickerViewController *)dp).delegate = gSndDel;
    [TopVC() presentViewController:dp animated:YES completion:nil];
}
static void NDSoundMenu(void) {
    NDPanelOpen(@"Âm thanh", @"TIẾNG CLICK KHI BẤM", ^NSArray *{
        id mv = [[NSUserDefaults standardUserDefaults] objectForKey:@"nd.snd.mode"]; NSInteger m = mv ? [mv integerValue] : -1;
        BOOL has = [[NSFileManager defaultManager] fileExistsAtPath:NDClickPath()];
        return @[@{@"items": @[
            NDR(@"Tắt tiếng", 0, m == 0, YES, ^{ [[NSUserDefaults standardUserDefaults] setInteger:0 forKey:@"nd.snd.mode"]; }),
            NDR(@"Âm hệ thống", 0, m == 1, YES, ^{ [[NSUserDefaults standardUserDefaults] setInteger:1 forKey:@"nd.snd.mode"]; }),
            NDR(has ? @"File của bạn" : @"File của bạn (chưa nhập)", 0, m == 2, YES, ^{ if (has) [[NSUserDefaults standardUserDefaults] setInteger:2 forKey:@"nd.snd.mode"]; else NDNote(@"Hãy nhập file mp3 trước"); }),
            NDR(@"Nhập file mp3…", 2, NO, NO, ^{ NDSoundImport(); }),
            NDR(@"Xong", 3, NO, NO, ^{})]}];
    });
}

static void NDMenuShow(void);
@interface NDHdrPick : NSObject <PHPickerViewControllerDelegate> @end
static NDHdrPick *gHdrPick;
static void NDHdrSaved(NSString *ext, NSString *kind) {
    dispatch_async(dispatch_get_main_queue(), ^{ NSUserDefaults *u = [NSUserDefaults standardUserDefaults]; [u setObject:ext forKey:@"nd.hdr.ext"]; [u setObject:kind forKey:@"nd.hdr.kind"]; [u setInteger:5 forKey:@"nd.art"]; gGifP = nil; gGifI = nil; gMenuTab = 2; After(0.35, ^{ NDMenuShow(); }); });
}
static void NDHdrClearOld(void) { for (NSString *e in @[@"gif", @"jpg", @"mov"]) [[NSFileManager defaultManager] removeItemAtPath:[NDHdrBase() stringByAppendingPathExtension:e] error:nil]; }
@implementation NDHdrPick
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil]; PHPickerResult *r = results.firstObject; if (!r) return;
    NSItemProvider *pv = r.itemProvider;
    if ([pv hasItemConformingToTypeIdentifier:@"public.movie"]) {
        [pv loadFileRepresentationForTypeIdentifier:@"public.movie" completionHandler:^(NSURL *url, NSError *e) {
            if (!url) return; NDHdrClearOld(); NSString *dst = [NDHdrBase() stringByAppendingPathExtension:@"mov"];
            if ([[NSFileManager defaultManager] copyItemAtURL:url toURL:[NSURL fileURLWithPath:dst] error:nil]) NDHdrSaved(@"mov", @"vid");
        }];
    } else {
        NSString *tid = [pv hasItemConformingToTypeIdentifier:@"com.compuserve.gif"] ? @"com.compuserve.gif" : @"public.image";
        [pv loadDataRepresentationForTypeIdentifier:tid completionHandler:^(NSData *d, NSError *e) {
            if (!d.length) return; BOOL gif = d.length > 6 && memcmp(d.bytes, "GIF8", 4) == 0; NSString *ext = gif ? @"gif" : @"jpg";
            if (!gif) { UIImage *im = [UIImage imageWithData:d]; NSData *j = im ? UIImageJPEGRepresentation(im, 0.92) : nil; if (!j) return; d = j; }
            NDHdrClearOld(); if ([d writeToFile:[NDHdrBase() stringByAppendingPathExtension:ext] atomically:YES]) NDHdrSaved(ext, gif ? @"gif" : @"img");
        }];
    }
}
@end
static void NDHdrImport(void) {
    Class pc = NSClassFromString(@"PHPickerViewController"), cc = NSClassFromString(@"PHPickerConfiguration"); if (!pc || !cc) { NDNote(@"Máy không mở được thư viện ảnh"); return; }
    PHPickerConfiguration *cfg = [[cc alloc] init]; cfg.filter = [PHPickerFilter anyFilterMatchingSubfilters:@[[PHPickerFilter imagesFilter], [PHPickerFilter videosFilter]]]; cfg.selectionLimit = 1;
    PHPickerViewController *p = [[pc alloc] initWithConfiguration:cfg]; gHdrPick = [NDHdrPick new]; p.delegate = gHdrPick;
    [TopVC() presentViewController:p animated:YES completion:nil];
}
static void NDHeaderMenu(void) {
    NDPanelOpen(@"Ảnh header", @"ẢNH · GIF · VIDEO PHÍA TRÊN", ^NSArray *{
        NSUserDefaults *u = [NSUserDefaults standardUserDefaults]; NSInteger a = ArtSel(); BOOL has = NDHdrFile() != nil; CGFloat al = HdrAlpha();
        NSMutableArray *its = [NSMutableArray array]; NSArray *nm = @[@"Tắt", @"Tự đổi theo tab", @"Nhân vật 1", @"Nhân vật 2", @"Nhân vật 3"];
        for (NSInteger q = 0; q < 5; q++) { NSInteger qq = q; [its addObject:NDR(nm[q], 0, a == q, YES, ^{ [u setInteger:qq forKey:@"nd.art"]; })]; }
        NSString *k = [u stringForKey:@"nd.hdr.kind"]; NSString *kn = [k isEqualToString:@"vid"] ? @"video" : ([k isEqualToString:@"gif"] ? @"GIF" : @"ảnh");
        [its addObject:NDR(has ? [NSString stringWithFormat:@"Của bạn (%@)", kn] : @"Của bạn (chưa nhập)", 0, a == 5, YES, ^{ if (NDHdrFile()) [u setInteger:5 forKey:@"nd.art"]; else NDNote(@"Hãy nhập ảnh, GIF hoặc video trước"); })];
        [its addObject:NDR(@"Nhập ảnh / GIF / video…", 2, NO, NO, ^{ NDHdrImport(); })];
        [its addObject:NDR([NSString stringWithFormat:@"Độ sáng ảnh: %d%%", (int)lround(al * 100)], 0, NO, YES, ^{ CGFloat n = al > 0.95 ? 0.4 : (al > 0.75 ? 1.0 : (al > 0.55 ? 0.82 : 0.65)); [u setDouble:n forKey:@"nd.hdr.alpha"]; })];
        [its addObject:NDR(@"Xong", 3, NO, NO, ^{ gMenuTab = 2; After(0.2, ^{ NDMenuShow(); }); })];
        return @[@{@"items": its}];
    });
}

// ===== Thông tin máy =====
static NSString *NDSys(const char *name) { size_t sz = 0; if (sysctlbyname(name, NULL, &sz, NULL, 0) != 0 || !sz) return @""; char *b = calloc(1, sz + 1); sysctlbyname(name, b, &sz, NULL, 0); NSString *r = [NSString stringWithUTF8String:b] ?: @""; free(b); return r; }
static NSString *NDBytes(double b) { return [NSByteCountFormatter stringFromByteCount:(long long)b countStyle:NSByteCountFormatterCountStyleFile]; }
static NSString *NDUp(NSTimeInterval t) { long s = (long)t, d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60; return d > 0 ? [NSString stringWithFormat:@"%ld ngày %ld giờ %ld phút", d, h, m] : [NSString stringWithFormat:@"%ld giờ %ld phút", h, m]; }
static NSString *NDModelName(NSString *i) {
    NSDictionary *m = @{@"iPhone10,1": @"iPhone 8", @"iPhone10,4": @"iPhone 8", @"iPhone10,2": @"iPhone 8 Plus", @"iPhone10,5": @"iPhone 8 Plus", @"iPhone10,3": @"iPhone X", @"iPhone10,6": @"iPhone X",
        @"iPhone11,2": @"iPhone XS", @"iPhone11,4": @"iPhone XS Max", @"iPhone11,6": @"iPhone XS Max", @"iPhone11,8": @"iPhone XR", @"iPhone12,1": @"iPhone 11", @"iPhone12,3": @"iPhone 11 Pro", @"iPhone12,5": @"iPhone 11 Pro Max", @"iPhone12,8": @"iPhone SE (2020)",
        @"iPhone13,1": @"iPhone 12 mini", @"iPhone13,2": @"iPhone 12", @"iPhone13,3": @"iPhone 12 Pro", @"iPhone13,4": @"iPhone 12 Pro Max", @"iPhone14,4": @"iPhone 13 mini", @"iPhone14,5": @"iPhone 13", @"iPhone14,2": @"iPhone 13 Pro", @"iPhone14,3": @"iPhone 13 Pro Max", @"iPhone14,6": @"iPhone SE (2022)",
        @"iPhone14,7": @"iPhone 14", @"iPhone14,8": @"iPhone 14 Plus", @"iPhone15,2": @"iPhone 14 Pro", @"iPhone15,3": @"iPhone 14 Pro Max", @"iPhone15,4": @"iPhone 15", @"iPhone15,5": @"iPhone 15 Plus", @"iPhone16,1": @"iPhone 15 Pro", @"iPhone16,2": @"iPhone 15 Pro Max",
        @"iPhone17,1": @"iPhone 16 Pro", @"iPhone17,2": @"iPhone 16 Pro Max", @"iPhone17,3": @"iPhone 16", @"iPhone17,4": @"iPhone 16 Plus"};
    return m[i] ?: i;
}
static NSString *NDChip(NSString *i) {
    if (![i hasPrefix:@"iPhone"]) return @"";
    NSInteger mj = [[i substringFromIndex:6] integerValue]; NSDictionary *c = @{@10: @"A11 Bionic", @11: @"A12 Bionic", @12: @"A13 Bionic", @13: @"A14 Bionic", @14: @"A15 Bionic", @15: @"A16 Bionic", @16: @"A17 Pro", @17: @"A18"};
    if (mj == 14 && ([i isEqualToString:@"iPhone14,7"] || [i isEqualToString:@"iPhone14,8"])) return @"A15 Bionic";
    return c[@(mj)] ?: @"";
}
static NSString *NDPerm(NSInteger st) { switch (st) { case 0: return @"Chưa hỏi"; case 1: return @"Bị hạn chế"; case 2: return @"Từ chối"; case 3: return @"Đã cấp"; case 4: return @"Cấp một phần"; } return @"?"; }
static NSString *gInfoDocSz;
static NSArray *NDInfoSections(void) {
    UIDevice *dv = [UIDevice currentDevice]; NSProcessInfo *pi = [NSProcessInfo processInfo]; UIScreen *sc = [UIScreen mainScreen]; NSDictionary *bi = [[NSBundle mainBundle] infoDictionary];
    NSString *mid = NDSys("hw.machine"); if (!mid.length || [mid hasPrefix:@"arm64"] || [mid hasPrefix:@"x86"]) mid = [pi.environment[@"SIMULATOR_MODEL_IDENTIFIER"] description] ?: mid;
    NSString *chip = NDChip(mid); struct utsname un; uname(&un);
    NSMutableArray *dev = [NSMutableArray arrayWithObjects:@[@"Máy", NDModelName(mid)], @[@"Mã máy", mid], nil];
    if (chip.length) [dev addObject:@[@"Chip", chip]];
    [dev addObjectsFromArray:@[@[@"Hệ điều hành", [NSString stringWithFormat:@"%@ %@", dv.systemName, dv.systemVersion]], @[@"Nhân hệ thống", [NSString stringWithFormat:@"Darwin %s", un.release]], @[@"Tên máy", dv.name ?: @"?"],
        @[@"CPU", [NSString stringWithFormat:@"%lu nhân (đang dùng %lu)", (unsigned long)pi.processorCount, (unsigned long)pi.activeProcessorCount]], @[@"RAM", NDBytes(pi.physicalMemory)],
        @[@"Nhiệt độ máy", ({ NSString *t = @"Bình thường"; switch (pi.thermalState) { case NSProcessInfoThermalStateFair: t = @"Hơi nóng"; break; case NSProcessInfoThermalStateSerious: t = @"Nóng"; break; case NSProcessInfoThermalStateCritical: t = @"Rất nóng"; break; default: break; } t; })],
        @[@"Tiết kiệm pin", pi.lowPowerModeEnabled ? @"Đang bật" : @"Tắt"], @[@"Đã bật máy", NDUp(pi.systemUptime)]]];
    dv.batteryMonitoringEnabled = YES; float lv = dv.batteryLevel; NSString *bs = @"Không rõ"; switch (dv.batteryState) { case UIDeviceBatteryStateCharging: bs = @"Đang sạc"; break; case UIDeviceBatteryStateFull: bs = @"Đầy"; break; case UIDeviceBatteryStateUnplugged: bs = @"Không sạc"; break; default: break; }
    NSArray *scr = @[@[@"Kích thước", [NSString stringWithFormat:@"%.0f × %.0f pt", sc.bounds.size.width, sc.bounds.size.height]], @[@"Độ phân giải", [NSString stringWithFormat:@"%.0f × %.0f px", sc.nativeBounds.size.width, sc.nativeBounds.size.height]],
        @[@"Tỷ lệ / tần số", [NSString stringWithFormat:@"@%.0fx · %ld Hz", sc.scale, (long)sc.maximumFramesPerSecond]], @[@"Độ sáng", [NSString stringWithFormat:@"%d%%", (int)lround(sc.brightness * 100)]],
        @[@"Pin", lv < 0 ? @"Không rõ" : [NSString stringWithFormat:@"%d%% · %@", (int)lround(lv * 100), bs]]];
    NSDictionary *fa = nil; { NSURL *hu = [NSURL fileURLWithPath:NSHomeDirectory()]; fa = [hu resourceValuesForKeys:@[NSURLVolumeTotalCapacityKey, NSURLVolumeAvailableCapacityForImportantUsageKey, NSURLVolumeAvailableCapacityKey] error:nil]; }
    double tot = [fa[NSURLVolumeTotalCapacityKey] doubleValue], fre = [fa[NSURLVolumeAvailableCapacityForImportantUsageKey] doubleValue]; if (fre <= 0) fre = [fa[NSURLVolumeAvailableCapacityKey] doubleValue];
    mach_port_t hp = mach_host_self(); vm_size_t pg = 0; host_page_size(hp, &pg); vm_statistics64_data_t vs; mach_msg_type_number_t cnt = HOST_VM_INFO64_COUNT; double rf = 0;
    if (host_statistics64(hp, HOST_VM_INFO64, (host_info64_t)&vs, &cnt) == KERN_SUCCESS) rf = ((double)vs.free_count + (double)vs.inactive_count) * (double)pg;
    task_vm_info_data_t ti; mach_msg_type_number_t c2 = TASK_VM_INFO_COUNT; double fp = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&ti, &c2) == KERN_SUCCESS ? (double)ti.phys_footprint : 0;
    NSArray *mem = @[@[@"Bộ nhớ máy", tot > 0 ? NDBytes(tot) : @"?"], @[@"Còn trống", fre > 0 ? NDBytes(fre) : @"?"], @[@"Đã dùng", tot > 0 ? [NSString stringWithFormat:@"%@ (%d%%)", NDBytes(tot - fre), (int)lround((tot - fre) / tot * 100)] : @"?"],
        @[@"RAM còn trống", rf > 0 ? NDBytes(rf) : @"?"], @[@"RAM app đang dùng", fp > 0 ? NDBytes(fp) : @"?"], @[@"RAM app còn được cấp", NDBytes((double)os_proc_available_memory())]];
    NSString *wifi = nil, *cell = nil; struct ifaddrs *ifs = NULL;
    if (getifaddrs(&ifs) == 0) { for (struct ifaddrs *p = ifs; p; p = p->ifa_next) { if (!p->ifa_addr || !(p->ifa_flags & IFF_UP) || p->ifa_addr->sa_family != AF_INET) continue; char buf[INET_ADDRSTRLEN]; inet_ntop(AF_INET, &((struct sockaddr_in *)p->ifa_addr)->sin_addr, buf, sizeof buf); NSString *n = @(p->ifa_name); if ([n isEqualToString:@"en0"]) wifi = @(buf); else if ([n hasPrefix:@"pdp_ip"] && !cell) cell = @(buf); } freeifaddrs(ifs); }
    NSLocale *lc = [NSLocale currentLocale]; NSString *lang = [NSLocale preferredLanguages].firstObject ?: @"?";
    NSArray *net = @[@[@"Wi-Fi", wifi ? [NSString stringWithFormat:@"Đang kết nối · %@", wifi] : @"Không có IP"], @[@"Dữ liệu di động", cell ? [NSString stringWithFormat:@"Có · %@", cell] : @"Không có"],
        @[@"Ngôn ngữ", lang], @[@"Khu vực", [lc objectForKey:NSLocaleCountryCode] ?: @"?"], @[@"Múi giờ", [NSTimeZone localTimeZone].name], @[@"Giao diện", sc.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark ? @"Tối" : @"Sáng"]];
    NSString *vn = bi[@"CFBundleShortVersionString"] ?: @"?", *bn = bi[@"CFBundleVersion"] ?: @"?";
    NSArray *app = @[@[@"Ứng dụng", bi[@"CFBundleDisplayName"] ?: (bi[@"CFBundleName"] ?: @"?")], @[@"Phiên bản", [NSString stringWithFormat:@"%@ (%@)", vn, bn]], @[@"Bundle ID", [NSBundle mainBundle].bundleIdentifier ?: @"?"],
        @[@"Mã tiến trình", [NSString stringWithFormat:@"%d", getpid()]], @[@"Tool", @"VideoStarTool 5.47.0"]];
    NSString *dir = ImgDir(); NSFileManager *fm = [NSFileManager defaultManager]; NSUInteger np = 0, ni = 0; double pb = 0;
    for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) { NSString *fp2 = [dir stringByAppendingPathComponent:f]; if ([f hasSuffix:@".preset"]) { np++; pb += [[fm attributesOfItemAtPath:fp2 error:nil] fileSize]; } else ni++; }
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject; NSUInteger l1 = 0, l2 = 0;
    for (int q = 0; q < 2; q++) { NSData *dd = [NSData dataWithContentsOfFile:[doc stringByAppendingPathComponent:q ? @"ngduong_lib2.json" : @"ngduong_lib.json"]]; id j = dd ? [NSJSONSerialization JSONObjectWithData:dd options:0 error:nil] : nil; if ([j isKindOfClass:[NSArray class]]) { if (q) l2 = [j count]; else l1 = [j count]; } }
    NSArray *tool = @[@[@"Bộ code đã lưu", [NSString stringWithFormat:@"%lu + %lu", (unsigned long)l1, (unsigned long)l2]], @[@"Preset đệm", [NSString stringWithFormat:@"%lu (%@)", (unsigned long)np, NDBytes(pb)]], @[@"File ảnh tạm", [NSString stringWithFormat:@"%lu", (unsigned long)ni]],
        @[@"Dung lượng Documents", gInfoDocSz ?: @"đang tính…"], @[@"Delay thao tác", [NSString stringWithFormat:@"%.2f giây", StepGap()]], @[@"Delay đổi Scene", [NSString stringWithFormat:@"%.1f giây", SceneGap()]]];
    NSInteger ph = -1; Class pcl = NSClassFromString(@"PHPhotoLibrary"); if (pcl) ph = ((NSInteger (*)(id, SEL, NSInteger))objc_msgSend)((id)pcl, NSSelectorFromString(@"authorizationStatusForAccessLevel:"), 2);
    NSArray *perm = @[@[@"Thư viện ảnh", ph < 0 ? @"?" : NDPerm(ph)], @[@"Camera", NDPerm([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo])], @[@"Micro", NDPerm([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio])]];
    return @[@[@"THIẾT BỊ", dev], @[@"MÀN HÌNH · PIN", scr], @[@"BỘ NHỚ", mem], @[@"MẠNG · KHU VỰC", net], @[@"ỨNG DỤNG", app], @[@"DỮ LIỆU TOOL", tool], @[@"QUYỀN ĐÃ CẤP CHO APP", perm]];
}
static UIView *NDInfoCard(NSString *title, NSArray *rows, CGFloat *outH) {
    CGFloat RH = 32, TH = 30, h = TH + rows.count * RH + 8; UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 300, h)];
    v.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05]; v.layer.cornerRadius = 14; v.layer.borderWidth = 0.5; v.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor; v.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UILabel *tl = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, 260, 14)]; tl.text = title; tl.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold]; tl.textColor = [UIColor colorWithWhite:1 alpha:0.4]; tl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    NSMutableAttributedString *as = [[NSMutableAttributedString alloc] initWithString:title attributes:@{NSKernAttributeName: @1.4, NSFontAttributeName: tl.font, NSForegroundColorAttributeName: tl.textColor}]; tl.attributedText = as; [v addSubview:tl];
    for (NSUInteger i = 0; i < rows.count; i++) {
        CGFloat y = TH + i * RH; UILabel *k = [[UILabel alloc] initWithFrame:CGRectMake(14, y, 120, RH)]; k.text = rows[i][0]; k.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular]; k.textColor = [UIColor colorWithWhite:1 alpha:0.5]; k.adjustsFontSizeToFitWidth = YES; k.minimumScaleFactor = 0.75; [v addSubview:k];
        UILabel *x = [[UILabel alloc] initWithFrame:CGRectMake(138, y, 148, RH)]; x.text = rows[i][1]; x.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium]; x.textColor = [UIColor colorWithWhite:1 alpha:0.92]; x.textAlignment = NSTextAlignmentRight; x.adjustsFontSizeToFitWidth = YES; x.minimumScaleFactor = 0.55; x.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleLeftMargin; [v addSubview:x];
        if (i + 1 < rows.count) { UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(14, y + RH - 0.5, 272, 0.5)]; ln.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07]; ln.autoresizingMask = UIViewAutoresizingFlexibleWidth; [v addSubview:ln]; }
    }
    if (outH) *outH = h; return v;
}
static void NDInfoCalcSize(void) {
    gInfoDocSz = nil;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        unsigned long long t = 0; NSFileManager *fm = [NSFileManager defaultManager]; NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
        NSDirectoryEnumerator *en = [fm enumeratorAtPath:doc]; for (NSString *f in en) { NSDictionary *a = en.fileAttributes; if ([a[NSFileType] isEqualToString:NSFileTypeRegular]) t += [a fileSize]; }
        NSString *r = NDBytes((double)t);
        dispatch_async(dispatch_get_main_queue(), ^{ gInfoDocSz = r; if (gPanel && [gPanelTitle isEqualToString:@"Thông tin"]) NDPanelRefresh(); });
    });
}
static void NDInfoMenu(void) {
    NDInfoCalcSize();
    NDPanelOpen(@"Thông tin", @"MÁY · APP · BỘ NHỚ · QUYỀN", ^NSArray *{
        NSArray *secs = NDInfoSections(); NSMutableArray *its = [NSMutableArray array];
        for (NSArray *sct in secs) { CGFloat h = 0; UIView *v = NDInfoCard(sct[0], sct[1], &h); [its addObject:@{@"k": @"view", @"v": v, @"h": @(h)}]; }
        [its addObject:NDR(@"Sao chép tất cả", 0, NO, YES, ^{ NSMutableString *o = [NSMutableString string]; for (NSArray *sct in NDInfoSections()) { [o appendFormat:@"[%@]\n", sct[0]]; for (NSArray *r in sct[1]) [o appendFormat:@"%@: %@\n", r[0], r[1]]; [o appendString:@"\n"]; } [UIPasteboard generalPasteboard].string = o; })];
        [its addObject:NDR(@"Làm mới", 0, NO, YES, ^{ NDInfoCalcSize(); })];
        [its addObject:NDR(@"Xong", 3, NO, NO, ^{ gMenuTab = 3; After(0.2, ^{ NDMenuShow(); }); })];
        return @[@{@"items": its}];
    });
}
static void NDMenuShow(void) {
    if (gPanel) { NDPanelClose(nil); return; }
    NDPanelOpen(NDNAME, @"Giữ 3 giây ở chỗ trống để mở lại", ^NSArray *{
        NSMutableArray *top = [NSMutableArray array];
        if (gBulk) [top addObject:NDR(@"■  Dừng nhập", 1, NO, NO, ^{ gBulkCancel = YES; Log(@"[bulk] người dùng bấm Dừng"); })];
        NSArray *all = @[
            NDT(@"qrcode", @"Nhập QR", @"Nhập hàng loạt từ ảnh QR", ^{ BulkBegin(); }),
            NDT(@"photo.on.rectangle", @"Thay media", @"Thay ảnh hoặc video vào layer", ^{ StartReplace(); }),
            NDT(@"books.vertical", @"Thư viện", @"Các bộ code đã lưu", ^{ LibOpenKind(0); }),
            NDT(@"timer", @"Delay", @"Tốc độ thao tác", ^{ NDDelayMenu(); }),
            NDT(@"arrow.left.arrow.right", @"Delay đổi Scene", SceneGap() < 0.001 ? @"Đang: không chờ" : [NSString stringWithFormat:@"Đang: chờ %.1f giây", SceneGap()], ^{ NDSceneDelayMenu(); }),
            NDT(@"speaker.wave.2", @"Âm thanh", @"Tiếng click, nhập mp3, cắt đoạn", ^{ NDSoundMenu(); }),
            NDT(@"photo", @"Ảnh header", ({ NSInteger a = ArtSel(); a == 0 ? @"Đang: tắt" : (a == 1 ? @"Đang: tự đổi theo tab" : (a == 5 ? @"Đang: của bạn (ảnh / GIF / video)" : [NSString stringWithFormat:@"Đang: nhân vật %ld", (long)a - 1])); }), ^{ NDHeaderMenu(); }),
            NDT(@"cube", @"Lớp 3D", [[NSUserDefaults standardUserDefaults] boolForKey:@"nd.skip3d"] ? @"Đang: tự bỏ qua, không hỏi" : @"Đang: dừng hỏi khi gặp 3D", ^{ NSUserDefaults *u = [NSUserDefaults standardUserDefaults]; [u setBool:![u boolForKey:@"nd.skip3d"] forKey:@"nd.skip3d"]; After(0.3, ^{ NDMenuShow(); }); }),
            NDT(@"list.number", @"Khoảng code", ({ NSUserDefaults *u = [NSUserDefaults standardUserDefaults]; NSInteger lo = [u integerForKey:@"nd.rangeFrom"], hi = [u integerForKey:@"nd.rangeTo"]; (lo > 0 || hi > 0) ? [NSString stringWithFormat:@"Đang: chỉ nhập code %ld đến %@", (long)MAX(lo, 1), hi > 0 ? [NSString stringWithFormat:@"%ld", (long)hi] : @"cuối"] : @"Đang: nhập tất cả"; }), ^{
                UITextField *f1 = [UITextField new], *f2 = [UITextField new]; NSUserDefaults *u = [NSUserDefaults standardUserDefaults];
                f1.placeholder = @"Từ code số (để trống = đầu)"; f2.placeholder = @"Đến code số (để trống = cuối)";
                for (UITextField *f in @[f1, f2]) { f.keyboardType = UIKeyboardTypeNumberPad; f.translatesAutoresizingMaskIntoConstraints = YES; }
                if ([u integerForKey:@"nd.rangeFrom"] > 0) f1.text = [NSString stringWithFormat:@"%ld", (long)[u integerForKey:@"nd.rangeFrom"]];
                if ([u integerForKey:@"nd.rangeTo"] > 0) f2.text = [NSString stringWithFormat:@"%ld", (long)[u integerForKey:@"nd.rangeTo"]];
                NDPanelOpen(@"Khoảng code", @"CHỈ NHẬP MỘT ĐOẠN TRONG DANH SÁCH ẢNH QR", ^NSArray *{
                    return @[@{@"items": @[@{@"k": @"field", @"v": f1}, @{@"k": @"field", @"v": f2},
                        NDR(@"Lưu", 2, NO, NO, ^{ [u setInteger:MAX(0, f1.text.integerValue) forKey:@"nd.rangeFrom"]; [u setInteger:MAX(0, f2.text.integerValue) forKey:@"nd.rangeTo"]; }),
                        NDR(@"Nhập tất cả", 3, NO, NO, ^{ [u setInteger:0 forKey:@"nd.rangeFrom"]; [u setInteger:0 forKey:@"nd.rangeTo"]; })]}];
                });
            }),
            NDT(@"trash", @"Xóa bộ nhớ đệm", @"Xóa preset đã lưu, tải lại khi nhập", ^{
                NSFileManager *fm = [NSFileManager defaultManager]; NSString *dir = ImgDir(); NSUInteger n = 0;
                for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) if ([f hasSuffix:@".preset"]) { [fm removeItemAtPath:[dir stringByAppendingPathComponent:f] error:nil]; n++; }
                [gDataCache removeAllObjects]; Log([NSString stringWithFormat:@"[cache] đã xóa %lu preset", (unsigned long)n]);
                NDPanelOpen(@"Đã xóa", @"", ^NSArray *{ return @[@{@"items": @[@{@"k": @"text", @"t": [NSString stringWithFormat:@"Đã xóa %lu preset trong bộ nhớ đệm.", (unsigned long)n]}, NDR(@"Xong", 2, NO, NO, ^{})]}]; });
            }),
            NDT(@"scope", @"Quét hàm app", @"Ghi tên hàm vào Nhật ký để làm thêm", ^{
                NSMutableString *out = [NSMutableString string]; NSUInteger total = 0;
                NSArray *cls = @[@"MultiLayerWizEffectVC", @"MultiLayerEngine", @"ProjectFileManager", @"VideoReviewEditVC", @"MultiLayerNavController", @"QRCodeManager"];
                NSArray *keys = @[@"clear", @"merge", @"combine", @"loop", @"clip", @"scene", @"delete", @"remove", @"reset", @"layer", @"preview", @"scaling", @"overwrite"];
                for (NSString *cn in cls) {
                    Class c = NSClassFromString(cn); if (!c) { [out appendFormat:@"%@: không có\n", cn]; continue; }
                    for (int meta = 0; meta < 2; meta++) {
                        unsigned n = 0; Method *ms = class_copyMethodList(meta ? object_getClass(c) : c, &n);
                        for (unsigned i = 0; i < n; i++) {
                            NSString *sn = NSStringFromSelector(method_getName(ms[i])), *l = sn.lowercaseString; BOOL hit = NO;
                            for (NSString *k in keys) if ([l containsString:k]) { hit = YES; break; }
                            if (hit && total < 400) { total++; [out appendFormat:@"%@ %@[%@] %s\n", cn, meta ? @"+" : @"-", sn, method_getTypeEncoding(ms[i]) ?: ""]; }
                        }
                        free(ms);
                    }
                }
                Log([NSString stringWithFormat:@"[quét] %lu hàm\n%@", (unsigned long)total, out]);
                NDPanelOpen(@"Đã quét", @"", ^NSArray *{ return @[@{@"items": @[@{@"k": @"text", @"t": [NSString stringWithFormat:@"Ghi %lu hàm vào Nhật ký. Mở Nhật ký, chép hết gửi cho mình.", (unsigned long)total]}, NDR(@"Xong", 2, NO, NO, ^{})]}]; });
            }),
            NDT(@"doc.text", @"Nhật ký", @"Xem lỗi khi cần", ^{ ShowLogGlass(); }),
            NDT(@"info.circle", @"Thông tin", @"Máy, app, bộ nhớ, pin, quyền", ^{ NDInfoMenu(); })];
        NSArray *grp = @[@[@0, @1, @2], @[@8, @9, @10], @[@3, @4, @5, @6, @7], @[@12, @11]];
        NSMutableArray *acts = [NSMutableArray array];
        for (NSInteger q = 0; q < 4; q++) { NSInteger qq = q; [acts addObject:[^{ gMenuTab = qq; } copy]]; }
        NSMutableArray *its = [NSMutableArray array];
        [its addObject:@{@"k": @"tabbar", @"labels": @[@"Menu", @"Công cụ", @"Cài đặt", @"Khác"], @"sel": @(gMenuTab), @"acts": acts}];
        for (NSNumber *n in grp[MIN(MAX(gMenuTab, 0), 3)]) if (n.integerValue < (NSInteger)all.count) [its addObject:all[n.integerValue]];
        return @[@{@"items": top}, @{@"items": its}];
    });
}
static void NativeMenu(void) { NDMenuShow(); }



static BOOL NDVisible(UIView *v) {
    if (!v.window) return NO;
    for (UIView *x = v; x; x = x.superview) if (x.hidden || x.alpha < 0.05) return NO;
    return CGRectIntersectsRect([v convertRect:v.bounds toView:nil], v.window.bounds);
}
static UIButton *NDFindBtn(UIView *v, NSString *t, int d) {
    if (d > 12) return nil;
    for (UIView *x in v.subviews) {
        if ([x isKindOfClass:[UIButton class]] && x.tag != 0x4E44 && x.tag != 0x4E45 && x.tag != 0x4E46 && x.tag != 0x4E47 && x.tag != 0x4E48) {
            NSString *tt = ((UIButton *)x).titleLabel.text; if (!tt) tt = [(UIButton *)x titleForState:UIControlStateNormal];
            if (tt && [tt caseInsensitiveCompare:t] == NSOrderedSame && NDVisible(x)) return (UIButton *)x;
        }
        UIButton *r = NDFindBtn(x, t, d + 1); if (r) return r;
    }
    return nil;
}
static UIButton *NDFindMerge(UIView *w) {
    NSArray *names = @[@"Hợp nhất", @"Merge", @"Combine", @"Fusionner", @"Fusionar", @"Zusammenführen", @"Unisci", @"Mesclar", @"Unir", @"合并", @"合併", @"結合", @"統合", @"병합", @"Объединить", @"Слияние", @"Gabung", @"Birleştir", @"รวม", @"Samenvoegen", @"Scalić", @"Sammanfoga", @"دمج"];
    for (NSString *n in names) { UIButton *b = NDFindBtn(w, n, 0); if (b) return b; }
    return nil;
}
static void NDCollectBtns(UIView *v, NSMutableArray *acc, int d) {
    if (d > 14) return;
    for (UIView *x in v.subviews) {
        if ([x isKindOfClass:[UIControl class]] && x.tag != 0x4E44 && x.tag != 0x4E45 && x.tag != 0x4E46 && x.tag != 0x4E47 && x.tag != 0x4E48 && NDVisible(x)) [acc addObject:x];
        NDCollectBtns(x, acc, d + 1);
    }
}
// nút 3D có thể chỉ là ảnh (không có chữ) -> tìm theo vị trí: nút nằm ở dải đen dưới thanh trên, bên phải, lấy nút bên trái nhất
static UIButton *NDFindByGeom(UIWindow *w) {
    NSMutableArray *all = [NSMutableArray array]; NDCollectBtns(w, all, 0);
    static BOOL dumped;
    if (!dumped && all.count) { dumped = YES; NSMutableString *o = [NSMutableString stringWithString:@"[ui] điều khiển trên màn:"];
        for (UIView *b in all) { CGRect r = [b convertRect:b.bounds toView:nil]; if (r.origin.y < 260) [o appendFormat:@"\n   %@ '%@' x%.0f y%.0f %.0fx%.0f", NSStringFromClass([b class]), [b isKindOfClass:[UIButton class]] ? (((UIButton *)b).titleLabel.text ?: @"") : @"", r.origin.x, r.origin.y, r.size.width, r.size.height]; }
        Log(o); }
    UIButton *best = nil; CGFloat bx = 1e9; CGFloat W = w.bounds.size.width;
    for (UIView *b in all) {
        if (![b isKindOfClass:[UIButton class]]) continue;
        CGRect r = [b convertRect:b.bounds toView:nil];
        if (r.size.width < 28 || r.size.width > 64 || r.size.height < 28 || r.size.height > 64) continue;
        if (r.origin.y < 85 || r.origin.y > 170 || r.origin.x < W * 0.5) continue;
        if (r.origin.x < bx) { bx = r.origin.x; best = (UIButton *)b; }
    }
    return best;
}
static UIButton *NDMake(NSInteger tag, NSString *title, UIFont *font, UIColor *tc, void (^tap)(void)) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom]; b.tag = tag;
    [b setTitle:title forState:UIControlStateNormal]; [b setTitleColor:tc forState:UIControlStateNormal];
    [b setTitleColor:[tc colorWithAlphaComponent:0.5] forState:UIControlStateHighlighted];
    b.titleLabel.font = font; b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
    NDAdd(b, ^(UIAction *a) { Tap(); tap(); });
    NDBlk *k = [NDBlk new]; k->h = ^{ Tap(); NativeMenu(); };
    objc_setAssociatedObject(b, "ndhold", k, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:k action:@selector(fire:)]; lp.minimumPressDuration = 0.6; [b addGestureRecognizer:lp];
    return b;
}
static void NativeCodeEntry(void) { if (gBulk) return; if (!FindWiz()) return; PresentPicker(1, 6, NO); }
static UIImage *NDGlyph(BOOL qr, CGFloat S) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S)] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef g = rc.CGContext; UIColor *w = [UIColor colorWithWhite:1 alpha:0.96]; [w setFill]; [w setStroke];
        if (qr) {
            CGFloat m = S * 0.1, f = S * 0.32, lw = S * 0.07;
            CGContextSetLineWidth(g, lw);
            CGFloat xs[3] = {m, S - m - f, m}, ys[3] = {m, m, S - m - f};
            for (int i = 0; i < 3; i++) {
                CGContextStrokeRect(g, CGRectMake(xs[i] + lw / 2, ys[i] + lw / 2, f - lw, f - lw));
                CGContextFillRect(g, CGRectMake(xs[i] + f * 0.3, ys[i] + f * 0.3, f * 0.4, f * 0.4));
            }
            CGFloat d = S * 0.11; CGFloat px[4] = {0.52, 0.72, 0.52, 0.76}, py[4] = {0.52, 0.52, 0.74, 0.76};
            for (int i = 0; i < 4; i++) CGContextFillRect(g, CGRectMake(px[i] * S, py[i] * S, d, d));
        } else {
            CGFloat m = S * 0.12, lw = S * 0.075; CGRect fr = CGRectMake(m, m + S * 0.04, S - 2 * m, S - 2 * m - S * 0.08);
            CGContextSetLineWidth(g, lw);
            [[UIBezierPath bezierPathWithRoundedRect:CGRectInset(fr, lw / 2, lw / 2) cornerRadius:S * 0.12] stroke];
            CGContextFillEllipseInRect(g, CGRectMake(fr.origin.x + fr.size.width * 0.58, fr.origin.y + fr.size.height * 0.2, S * 0.14, S * 0.14));
            UIBezierPath *mt = [UIBezierPath bezierPath]; CGFloat bx = fr.origin.x + lw, by = CGRectGetMaxY(fr) - lw, rx = CGRectGetMaxX(fr) - lw;
            [mt moveToPoint:CGPointMake(bx, by)]; [mt addLineToPoint:CGPointMake(bx + (rx - bx) * 0.34, by - S * 0.26)];
            [mt addLineToPoint:CGPointMake(bx + (rx - bx) * 0.58, by - S * 0.08)]; [mt addLineToPoint:CGPointMake(bx + (rx - bx) * 0.74, by - S * 0.18)];
            [mt addLineToPoint:CGPointMake(rx, by)]; [mt closePath]; [mt fill];
        }
    }];
}
static void NativeScan(void) {
    UIWindow *w = KeyWindow(); if (!w) return;
    static __weak UIView *gRepBtn, *gQRBtn, *gCodeBtn, *gBgBtn;
    UIButton *merge = NDFindMerge(w), *d3 = NDFindBtn(w, @"3D", 0);
    if (!d3 && !merge && FindWiz()) d3 = NDFindByGeom(w);
    if (merge && merge.superview) {
        UIView *par = merge.superview; CGRect f = merge.frame;
        UIButton *q = (UIButton *)gQRBtn;
        if (q && q.superview != par) { [q removeFromSuperview]; q = nil; }
        if (!q) {
            UIColor *tc = [merge titleColorForState:UIControlStateNormal] ?: UIColor.whiteColor;
            q = NDMake(0x4E45, @"Nhập QR", merge.titleLabel.font ?: [UIFont systemFontOfSize:19 weight:UIFontWeightMedium], tc, ^{ BulkBegin(); });
            [par addSubview:q]; gQRBtn = q;
        }
        CGFloat bw = 112, bh = MIN(f.size.height, 52), x = MIN(par.bounds.size.width - bw - 10, CGRectGetMaxX(f) + 20);
        q.frame = CGRectMake(x, f.origin.y + (f.size.height - bh) / 2, bw, bh); [par bringSubviewToFront:q];
    } else if (gQRBtn) { [gQRBtn removeFromSuperview]; gQRBtn = nil; }
    if (d3 && d3.superview && !merge) {
        UIView *par = d3.superview; CGRect f = d3.frame; CGFloat bw = 38, gap = 7;
        UIButton *r = (UIButton *)gRepBtn, *cb = (UIButton *)gCodeBtn, *bb = (UIButton *)gBgBtn;
        if (bb && bb.superview != par) { [bb removeFromSuperview]; bb = nil; }
        if (r && r.superview != par) { [r removeFromSuperview]; r = nil; }
        if (cb && cb.superview != par) { [cb removeFromSuperview]; cb = nil; }
        UIFont *font = [UIFont systemFontOfSize:1];
        void (^style)(UIButton *) = ^(UIButton *x) {
            x.backgroundColor = [UIColor colorWithWhite:0.17 alpha:1]; x.layer.cornerRadius = 12; x.clipsToBounds = YES;
            x.layer.borderWidth = 1.6; x.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.92].CGColor;
        };
        if (!r) { r = NDMake(0x4E44, @"", font, UIColor.whiteColor, ^{ StartReplace(); }); style(r); [r setImage:NDGlyph(NO, 22) forState:UIControlStateNormal]; r.accessibilityLabel = @"Thay media"; [par addSubview:r]; gRepBtn = r; }
        if (!cb) { cb = NDMake(0x4E46, @"", font, UIColor.whiteColor, ^{ NativeCodeEntry(); }); style(cb); [cb setImage:NDGlyph(YES, 22) forState:UIControlStateNormal]; cb.accessibilityLabel = @"Nhập code"; [par addSubview:cb]; gCodeBtn = cb; }
        if (!bb) {
            bb = NDMake(0x4E47, @"", font, UIColor.whiteColor, ^{ LibOpenKind(0); }); style(bb);
            UIImageSymbolConfiguration *sc = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium];
            UIImage *gi = [[UIImage systemImageNamed:@"books.vertical" withConfiguration:sc] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            if (!gi) gi = [[UIImage systemImageNamed:@"photo.on.rectangle" withConfiguration:sc] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            bb.tintColor = UIColor.whiteColor; [bb setImage:gi forState:UIControlStateNormal]; bb.accessibilityLabel = @"Thư viện"; [par addSubview:bb]; gBgBtn = bb;
        }
        r.frame = CGRectMake(f.origin.x - gap - bw, f.origin.y, bw, f.size.height);
        cb.frame = CGRectMake(r.frame.origin.x - gap - bw, f.origin.y, bw, f.size.height);
        bb.frame = CGRectMake(cb.frame.origin.x - gap - bw, f.origin.y, bw, f.size.height);
        [par bringSubviewToFront:r]; [par bringSubviewToFront:cb]; [par bringSubviewToFront:bb];
    } else { if (gRepBtn) { [gRepBtn removeFromSuperview]; gRepBtn = nil; } if (gCodeBtn) { [gCodeBtn removeFromSuperview]; gCodeBtn = nil; } if (gBgBtn) { [gBgBtn removeFromSuperview]; gBgBtn = nil; } }
}
static void NativeBtnInstall(UIViewController *vc) { NativeScan(); }
static void h_wDA(id self, SEL _cmd, BOOL a) { ((void (*)(id, SEL, BOOL))o_wDA)(self, _cmd, a); @try { NativeBtnInstall(self); } @catch (NSException *e) {} }
static void h_wLay(id self, SEL _cmd) { ((void (*)(id, SEL))o_wLay)(self, _cmd); @try { UIView *b = [[(UIViewController *)self view] viewWithTag:0x4E44]; if (b) [b.superview bringSubviewToFront:b]; } @catch (NSException *e) {} }


// Nút nổi dễ thương: bóng hồng pastel có mặt cười, trái tim nhỏ, lắc nhẹ
static UIBezierPath *NDHeartPath(CGFloat w, CGFloat h) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(w / 2, h)];
    [p addCurveToPoint:CGPointMake(0, h * 0.3) controlPoint1:CGPointMake(w * 0.15, h * 0.85) controlPoint2:CGPointMake(0, h * 0.6)];
    [p addCurveToPoint:CGPointMake(w / 2, h * 0.25) controlPoint1:CGPointMake(0, -h * 0.05) controlPoint2:CGPointMake(w * 0.45, 0)];
    [p addCurveToPoint:CGPointMake(w, h * 0.3) controlPoint1:CGPointMake(w * 0.55, 0) controlPoint2:CGPointMake(w, -h * 0.05)];
    [p addCurveToPoint:CGPointMake(w / 2, h) controlPoint1:CGPointMake(w, h * 0.6) controlPoint2:CGPointMake(w * 0.85, h * 0.85)];
    [p closePath]; return p;
}
static UIView *HoloStar(CGFloat S, BOOL glass);
static UIView *BowIcon(CGFloat S) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.userInteractionEnabled = NO;
    v.backgroundColor = UIColor.clearColor;   // chỉ có cái nơ, không nền tròn
    v.layer.shadowColor = UIColor.whiteColor.CGColor; v.layer.shadowOpacity = 0.3; v.layer.shadowRadius = 5; v.layer.shadowOffset = CGSizeZero;
    CGPoint c = CGPointMake(S / 2, S / 2 - S * 0.04);
    UIBezierPath *p = [UIBezierPath bezierPath];
    for (int sd = -1; sd <= 1; sd += 2) {
        CGFloat q = sd; (void)q;
        [p moveToPoint:c];
        [p addCurveToPoint:CGPointMake(c.x + q * S * 0.30, c.y - S * 0.17) controlPoint1:CGPointMake(c.x + q * S * 0.08, c.y - S * 0.12) controlPoint2:CGPointMake(c.x + q * S * 0.22, c.y - S * 0.21)];
        [p addQuadCurveToPoint:CGPointMake(c.x + q * S * 0.30, c.y + S * 0.17) controlPoint:CGPointMake(c.x + q * S * 0.37, c.y)];
        [p addCurveToPoint:c controlPoint1:CGPointMake(c.x + q * S * 0.22, c.y + S * 0.21) controlPoint2:CGPointMake(c.x + q * S * 0.08, c.y + S * 0.12)];
        [p closePath];
        UIBezierPath *t = [UIBezierPath bezierPath];
        [t moveToPoint:CGPointMake(c.x + q * S * 0.02, c.y + S * 0.04)];
        [t addLineToPoint:CGPointMake(c.x + q * S * 0.17, c.y + S * 0.31)];
        [t addLineToPoint:CGPointMake(c.x + q * S * 0.07, c.y + S * 0.29)];
        [t addLineToPoint:CGPointMake(c.x + q * S * 0.00, c.y + S * 0.12)]; [t closePath];
        [p appendPath:t];
    }
    [p appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(c.x - S * 0.065, c.y - S * 0.08, S * 0.13, S * 0.16) cornerRadius:S * 0.05]];
    CAShapeLayer *bw = [CAShapeLayer layer]; bw.frame = v.bounds; bw.path = p.CGPath; bw.fillColor = [UIColor colorWithWhite:0.05 alpha:1].CGColor; bw.strokeColor = [UIColor colorWithWhite:1 alpha:0.75].CGColor; bw.lineWidth = 0.9; bw.lineJoin = kCALineJoinRound; [v.layer addSublayer:bw];
    return v;
}
// Nút mở menu: trái tim đen bóng, viền bạc, sừng nhỏ và đôi cánh dơi (vẽ bằng đường cong, thiết kế riêng)
static UIView *BatHeartIcon(CGFloat S) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.userInteractionEnabled = NO;
    CGFloat k = S / 100.0, oy = (S - 60 * k) / 2;
    CGAffineTransform T = CGAffineTransformTranslate(CGAffineTransformMakeScale(k, k), 0, oy / k);
    UIBezierPath *(^P)(UIBezierPath *) = ^UIBezierPath *(UIBezierPath *p) { [p applyTransform:T]; return p; };
    UIBezierPath *(^mirror)(UIBezierPath *) = ^UIBezierPath *(UIBezierPath *p) { UIBezierPath *q = [p copy]; [q applyTransform:CGAffineTransformMake(-1, 0, 0, 1, 100, 0)]; return q; };
    // cánh
    UIBezierPath *wl = [UIBezierPath bezierPath];
    [wl moveToPoint:CGPointMake(25, 27)]; [wl addQuadCurveToPoint:CGPointMake(1, 6) controlPoint:CGPointMake(12, 8)];
    [wl addQuadCurveToPoint:CGPointMake(4, 32) controlPoint:CGPointMake(0, 20)]; [wl addQuadCurveToPoint:CGPointMake(12, 30) controlPoint:CGPointMake(8, 27)];
    [wl addQuadCurveToPoint:CGPointMake(11, 45) controlPoint:CGPointMake(8, 38)]; [wl addQuadCurveToPoint:CGPointMake(19, 38) controlPoint:CGPointMake(16, 38)];
    [wl addQuadCurveToPoint:CGPointMake(21, 51) controlPoint:CGPointMake(16, 46)]; [wl addQuadCurveToPoint:CGPointMake(27, 38) controlPoint:CGPointMake(24, 42)]; [wl closePath];
    UIBezierPath *vl = [UIBezierPath bezierPath];
    [vl moveToPoint:CGPointMake(26, 30)]; [vl addLineToPoint:CGPointMake(4, 32)]; [vl moveToPoint:CGPointMake(26, 31)]; [vl addLineToPoint:CGPointMake(11, 45)]; [vl moveToPoint:CGPointMake(26, 32)]; [vl addLineToPoint:CGPointMake(21, 51)]; [vl moveToPoint:CGPointMake(26, 29)]; [vl addLineToPoint:CGPointMake(3, 10)];
    UIBezierPath *wings = [UIBezierPath bezierPath]; [wings appendPath:P([wl copy])]; [wings appendPath:P(mirror(wl))];
    UIBezierPath *veins = [UIBezierPath bezierPath]; [veins appendPath:P([vl copy])]; [veins appendPath:P(mirror(vl))];
    CAGradientLayer *wg = [CAGradientLayer layer]; wg.frame = v.bounds; wg.colors = @[(id)[UIColor colorWithWhite:0.62 alpha:1].CGColor, (id)[UIColor colorWithWhite:0.16 alpha:1].CGColor, (id)[UIColor colorWithWhite:0.07 alpha:1].CGColor]; wg.startPoint = CGPointMake(0.5, 0); wg.endPoint = CGPointMake(0.5, 1);
    CAShapeLayer *wm = [CAShapeLayer layer]; wm.frame = v.bounds; wm.path = wings.CGPath; wm.fillColor = UIColor.blackColor.CGColor; wg.mask = wm; [v.layer addSublayer:wg];
    CAShapeLayer *wr = [CAShapeLayer layer]; wr.frame = v.bounds; wr.path = wings.CGPath; wr.fillColor = nil; wr.strokeColor = [UIColor colorWithWhite:0.9 alpha:0.95].CGColor; wr.lineWidth = MAX(0.8, S * 0.014); wr.lineJoin = kCALineJoinRound; [v.layer addSublayer:wr];
    CAShapeLayer *vn = [CAShapeLayer layer]; vn.frame = v.bounds; vn.path = veins.CGPath; vn.fillColor = nil; vn.strokeColor = [UIColor colorWithWhite:0.85 alpha:0.35].CGColor; vn.lineWidth = MAX(0.5, S * 0.008); [v.layer addSublayer:vn];
    // sừng
    UIBezierPath *hn = [UIBezierPath bezierPath]; [hn moveToPoint:CGPointMake(30, 21)]; [hn addQuadCurveToPoint:CGPointMake(28, 6) controlPoint:CGPointMake(25, 14)]; [hn addQuadCurveToPoint:CGPointMake(39, 15) controlPoint:CGPointMake(35, 8)]; [hn closePath];
    UIBezierPath *horns = [UIBezierPath bezierPath]; [horns appendPath:P([hn copy])]; [horns appendPath:P(mirror(hn))];
    CAShapeLayer *hs = [CAShapeLayer layer]; hs.frame = v.bounds; hs.path = horns.CGPath; hs.fillColor = [UIColor colorWithWhite:0.05 alpha:1].CGColor; hs.strokeColor = [UIColor colorWithWhite:0.92 alpha:1].CGColor; hs.lineWidth = MAX(0.8, S * 0.016); hs.lineJoin = kCALineJoinRound; [v.layer addSublayer:hs];
    // trái tim
    UIBezierPath *ht = [UIBezierPath bezierPath];
    [ht moveToPoint:CGPointMake(50, 55)]; [ht addCurveToPoint:CGPointMake(24, 32) controlPoint1:CGPointMake(41, 49) controlPoint2:CGPointMake(24, 43)];
    [ht addCurveToPoint:CGPointMake(37, 15) controlPoint1:CGPointMake(24, 22) controlPoint2:CGPointMake(29, 15)]; [ht addCurveToPoint:CGPointMake(50, 25) controlPoint1:CGPointMake(44, 15) controlPoint2:CGPointMake(48, 20)];
    [ht addCurveToPoint:CGPointMake(63, 15) controlPoint1:CGPointMake(52, 20) controlPoint2:CGPointMake(56, 15)]; [ht addCurveToPoint:CGPointMake(76, 32) controlPoint1:CGPointMake(71, 15) controlPoint2:CGPointMake(76, 22)];
    [ht addCurveToPoint:CGPointMake(50, 55) controlPoint1:CGPointMake(76, 43) controlPoint2:CGPointMake(59, 49)]; [ht closePath]; P(ht);
    CAGradientLayer *hg = [CAGradientLayer layer]; hg.frame = v.bounds; hg.colors = @[(id)[UIColor colorWithRed:0.20 green:0.19 blue:0.24 alpha:1].CGColor, (id)[UIColor colorWithWhite:0.02 alpha:1].CGColor]; hg.startPoint = CGPointMake(0.3, 0); hg.endPoint = CGPointMake(0.6, 1);
    CAShapeLayer *hm = [CAShapeLayer layer]; hm.frame = v.bounds; hm.path = ht.CGPath; hm.fillColor = UIColor.blackColor.CGColor; hg.mask = hm; [v.layer addSublayer:hg];
    UIBezierPath *hl = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(30, 19, 13, 6)]; [hl applyTransform:CGAffineTransformMakeRotation(-0.5)]; // vệt sáng
    CAShapeLayer *hlay = [CAShapeLayer layer]; hlay.frame = v.bounds; { UIBezierPath *q = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(30, 19, 13, 6)]; [q applyTransform:CGAffineTransformMake(1, 0, 0, 1, 0, 0)]; hlay.path = P(q).CGPath; } hlay.fillColor = [UIColor colorWithWhite:1 alpha:0.30].CGColor; hlay.transform = CATransform3DIdentity; [v.layer addSublayer:hlay];
    CAGradientLayer *rg = [CAGradientLayer layer]; rg.frame = v.bounds; rg.colors = @[(id)[UIColor colorWithWhite:1 alpha:1].CGColor, (id)[UIColor colorWithWhite:0.55 alpha:1].CGColor, (id)[UIColor colorWithWhite:0.95 alpha:1].CGColor, (id)[UIColor colorWithWhite:0.6 alpha:1].CGColor]; rg.startPoint = CGPointMake(0, 0); rg.endPoint = CGPointMake(1, 1);
    CAShapeLayer *rm = [CAShapeLayer layer]; rm.frame = v.bounds; rm.path = ht.CGPath; rm.fillColor = nil; rm.strokeColor = UIColor.blackColor.CGColor; rm.lineWidth = MAX(1.4, S * 0.03); rm.lineJoin = kCALineJoinRound; rg.mask = rm; [v.layer addSublayer:rg];
    v.layer.shadowColor = [UIColor colorWithRed:0.75 green:0.78 blue:1 alpha:1].CGColor; v.layer.shadowOpacity = 0.35; v.layer.shadowRadius = 7; v.layer.shadowOffset = CGSizeZero;
    CABasicAnimation *fl = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; fl.fromValue = @-1.5; fl.toValue = @1.5; fl.duration = 2.6; fl.autoreverses = YES; fl.repeatCount = HUGE_VALF; fl.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [v.layer addAnimation:fl forKey:@"f"];
    return v;
}
static UIView *VoltFabFace(CGFloat S) { return BatHeartIcon(S); }
static UIView *VoltFabInner(CGFloat S) {
    return VoltFabFace(S);
    UIImage *cu = nil;
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; v.userInteractionEnabled = NO;
    v.layer.shadowColor = [UIColor colorWithRed:0.95 green:0.45 blue:0.68 alpha:1].CGColor; v.layer.shadowRadius = 9; v.layer.shadowOpacity = 0.5; v.layer.shadowOffset = CGSizeMake(0, 4);
    UIImageView *iv = [[UIImageView alloc] initWithImage:cu]; iv.frame = v.bounds; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = S / 2; iv.layer.borderWidth = 2.5; iv.layer.borderColor = UIColor.whiteColor.CGColor; [v addSubview:iv];
    CABasicAnimation *bob = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; bob.fromValue = @-2.5; bob.toValue = @2.5; bob.duration = 1.4; bob.autoreverses = YES; bob.repeatCount = HUGE_VALF; bob.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [iv.layer addAnimation:bob forKey:@"bob"];
    return v;
}
static UIView *VoltFab(CGFloat S) {
    UIView *c = [[UIView alloc] initWithFrame:CGRectMake(0, 0, S, S)]; c.backgroundColor = UIColor.clearColor; c.alpha = 0.78;
    UIView *in = VoltFabInner(S); in.tag = 0x4E70; [c addSubview:in]; return c;
}
static void NDFabRefresh(void) {
    UIView *f = [NDUI shared].fab; if (!f) return;
    [[f viewWithTag:0x4E70] removeFromSuperview];
    UIView *in = VoltFabInner(f.bounds.size.width); in.tag = 0x4E70; [f addSubview:in];
}
@implementation NDUI
+ (instancetype)shared { static NDUI *s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [NDUI new]; }); return s; }

- (UIView *)cardAt:(CGFloat)y icon:(NSString *)icon title:(NSString *)title badge:(NSString *)badge
               sub:(NSString *)sub enabled:(BOOL)en {
    CGFloat w = self.W - 32;
    UIView *c = [[UIView alloc] initWithFrame:CGRectMake(16, y, w, 92)];
    c.backgroundColor = GW(0.06); c.layer.cornerRadius = 22;
    c.layer.borderWidth = 1; c.layer.borderColor = GW(en ? 0.22 : 0.10).CGColor;
    c.alpha = en ? 1 : 0.5;
    UIView *ib = [[UIView alloc] initWithFrame:CGRectMake(14, 20, 52, 52)];
    ib.backgroundColor = en ? GI() : GW(0.14); ib.layer.cornerRadius = 16;
    if (en) Glow(ib.layer, 10, 0.5);
    UIImageView *iv = [[UIImageView alloc] initWithImage:Sym(icon, 22)];
    iv.tintColor = en ? GInk() : GI(); iv.contentMode = UIViewContentModeCenter; iv.frame = ib.bounds;
    [ib addSubview:iv]; [c addSubview:ib];
    [c addSubview:Lbl(title, F(16.5, UIFontWeightBold), GI(), CGRectMake(80, 14, w - 80 - 40, 22))];
    UILabel *b = Lbl(badge, F(10.5, UIFontWeightHeavy), GInk(), CGRectZero);
    b.textAlignment = NSTextAlignmentCenter; b.backgroundColor = en ? GI() : GW(0.7);
    b.layer.cornerRadius = 9; b.clipsToBounds = YES;
    CGFloat bw = [badge sizeWithAttributes:@{NSFontAttributeName: b.font}].width + 18;
    b.frame = CGRectMake(80, 40, bw, 18); [c addSubview:b];
    UILabel *s = Lbl(sub, F(12, UIFontWeightRegular), GW(0.6), CGRectMake(80, 61, w - 80 - 40, 28));
    s.numberOfLines = 2; [c addSubview:s];
    if (en) {
        UIImageView *ch = [[UIImageView alloc] initWithImage:Sym(@"chevron.right", 15)];
        ch.tintColor = GW(0.8); ch.frame = CGRectMake(w - 34, 38, 16, 16); ch.contentMode = UIViewContentModeCenter; [c addSubview:ch];
        UILongPressGestureRecognizer *pr = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(cardPress:)]; pr.minimumPressDuration = 0; pr.cancelsTouchesInView = NO; pr.delegate = self; [c addGestureRecognizer:pr];
    }
    return c;
}

- (void)installIn:(UIWindow *)w {
    self.W = w.bounds.size.width;
    self.H = 446;

    UIView *fab = VoltFab(66); { CGFloat fx = 16 + 33, fy = w.bounds.size.height - 150 + 33; NSUserDefaults *ud = [NSUserDefaults standardUserDefaults]; if ([ud objectForKey:@"ngduong.fabx"]) { fx = [ud doubleForKey:@"ngduong.fabx"]; fy = [ud doubleForKey:@"ngduong.faby"]; } fx = MAX(32, MIN(w.bounds.size.width - 32, fx)); fy = MAX(50, MIN(w.bounds.size.height - 50, fy)); fab.center = CGPointMake(fx, fy); }
    fab.layer.shadowColor = UIColor.blackColor.CGColor; fab.layer.shadowRadius = 10; fab.layer.shadowOpacity = 0.25; fab.layer.shadowOffset = CGSizeMake(0, 4);
    [fab addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openSheet)]];
    [fab addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragFab:)]];
    { UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(fabHold:)]; lp.minimumPressDuration = 0.45; [fab addGestureRecognizer:lp]; }
    self.fab = fab; [w addSubview:fab];
    { UILongPressGestureRecognizer *hp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(holdMenu:)]; hp.minimumPressDuration = 3.0; hp.allowableMovement = 30; hp.cancelsTouchesInView = NO; hp.delaysTouchesBegan = NO; hp.delegate = self; [w addGestureRecognizer:hp]; }

    UIView *ov = [[NDPass alloc] initWithFrame:w.bounds];
    ov.hidden = YES; ov.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.overlay = ov;
    self.dim = [UIView new]; // không còn nền mờ: menu nổi, app phía sau vẫn thao tác được

    CGFloat TOPY = 112, CW = MIN(self.W - 24, 348), M = 14; CGFloat CH = 300;
    UIView *sh = [[UIView alloc] initWithFrame:CGRectMake((self.W - CW - 24) / 2, w.bounds.size.height * 0.5 - self.H / 2, CW + 24, self.H)];
    sh.backgroundColor = UIColor.clearColor; self.sheet = sh; [ov addSubview:sh];
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(12, 0, CW, self.H - 8)];
    card.layer.cornerRadius = 18; card.layer.shadowColor = UIColor.blackColor.CGColor; card.layer.shadowRadius = 22; card.layer.shadowOpacity = 0.5; card.layer.shadowOffset = CGSizeMake(0, 14); [sh addSubview:card];
    // kiểu Video Star: nền xám đen đặc, viền mảnh, góc bo nhẹ
    card.backgroundColor = [UIColor colorWithRed:0.105 green:0.105 blue:0.11 alpha:0.98]; card.layer.cornerRadius = 18;
    card.layer.borderWidth = 1; card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.22].CGColor; card.layer.shadowOpacity = 0.5; card.layer.shadowRadius = 22;
    // thanh nắm kéo
    UIView *grab = [[UIView alloc] initWithFrame:CGRectMake(CW / 2 - 18, 6, 36, 4)]; grab.backgroundColor = [UIColor colorWithWhite:1 alpha:0.45]; grab.layer.cornerRadius = 2; [card addSubview:grab];
    { UIPanGestureRecognizer *pg = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragSheet:)]; pg.delegate = self; pg.cancelsTouchesInView = NO; gSheetPan = pg; [sh addGestureRecognizer:pg]; }
    { UITapGestureRecognizer *rp = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(sheetRipple:)]; rp.cancelsTouchesInView = NO; rp.delegate = self; [sh addGestureRecognizer:rp]; }
    gCosHost = nil;

    // ---- đầu trang như thanh điều hướng của Video Star
    UILabel *nm = Lbl(NDNAME, F(18, UIFontWeightSemibold), [UIColor colorWithWhite:1 alpha:0.9], CGRectMake(CW / 2 - 80, 14, 160, 24)); nm.textAlignment = NSTextAlignmentCenter; [card addSubview:nm];
    UILabel *sub = Lbl(@"Sẵn sàng", F(11, UIFontWeightMedium), [UIColor colorWithWhite:1 alpha:0.45], CGRectMake(CW / 2 - 80, 38, 160, 14)); sub.textAlignment = NSTextAlignmentCenter; [card addSubview:sub];
    UIView *mc = StarView(26, [UIColor colorWithWhite:1 alpha:0.9]); mc.frame = CGRectMake(CW - M - 28, 15, 26, 26); [card addSubview:mc];
    UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
    x.frame = CGRectMake(M - 4, 12, 64, 32);
    [x setTitle:@"Đóng" forState:UIControlStateNormal]; [x setTitleColor:[UIColor colorWithWhite:1 alpha:0.95] forState:UIControlStateNormal]; x.titleLabel.font = F(17, UIFontWeightRegular); x.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [x addTarget:self action:@selector(closeSheet) forControlEvents:UIControlEventTouchUpInside]; [card addSubview:x];
    { UIView *hl = [[UIView alloc] initWithFrame:CGRectMake(0, 58, CW, 0.7)]; hl.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14]; [card addSubview:hl]; }

    // ---- thanh tab
    UIView *seg = [[UIView alloc] initWithFrame:CGRectMake(M, 70, CW - 2 * M, 34)];
    seg.backgroundColor = UIColor.clearColor; self.seg = seg; [card addSubview:seg];
    CGFloat sw2 = (seg.bounds.size.width - 6) / 2;
    UIView *th = [[UIView alloc] initWithFrame:CGRectMake(3, 31, sw2, 2.5)]; th.backgroundColor = GI(); th.layer.cornerRadius = 1.2; self.segThumb = th; [seg addSubview:th];
    self.tabA = [self tabButton:@"Chính" icon:@"heart.fill" x:3 w:sw2 tag:0];
    self.tabC = [self tabButton:@"Lịch sử" icon:@"clock.fill" x:3 + sw2 w:sw2 tag:1]; self.tabC.hidden = YES;
    self.tabB = [self tabButton:@"Thông tin" icon:@"star.fill" x:3 + sw2 w:sw2 tag:2];
    [seg addSubview:self.tabA]; [seg addSubview:self.tabC]; [seg addSubview:self.tabB];

    // ---- tab Chính: dải trạng thái + 4 ô bánh bèo
    CGRect CR = CGRectMake(12, TOPY, CW, CH);
    UIView *fv = [[UIView alloc] initWithFrame:CR]; self.featuresView = fv; [sh addSubview:fv];
    CGFloat fw = CW - 2 * M;
    UIView *strip = [[UIView alloc] initWithFrame:CGRectMake(M, 0, fw, 40)]; strip.backgroundColor = [UIColor colorWithWhite:0.17 alpha:1]; strip.layer.cornerRadius = 10; [fv addSubview:strip];
    self.hookLbl = Lbl(@"", F(11.5, UIFontWeightSemibold), GI(), CGRectMake(14, 5, fw - 28, 15)); self.countLbl = Lbl(@"", F(11, UIFontWeightMedium), GW(0.7), CGRectMake(14, 21, fw - 28, 14));
    self.hookLbl.adjustsFontSizeToFitWidth = YES; self.hookLbl.minimumScaleFactor = 0.7; self.countLbl.adjustsFontSizeToFitWidth = YES; self.countLbl.minimumScaleFactor = 0.7; [strip addSubview:self.hookLbl]; [strip addSubview:self.countLbl];
    CGFloat gw = (fw - 10) / 2, gh = 104;
    UIView *(^tile)(UIColor *, CGRect, NSString *, NSString *, NSString *, SEL) = ^UIView *(UIColor *fill, CGRect fr, NSString *ic, NSString *title, NSString *sb, SEL act) {
        UIView *t = [[UIView alloc] initWithFrame:fr]; t.backgroundColor = fill; t.layer.cornerRadius = 12; t.layer.borderWidth = 1.5; t.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.85].CGColor; t.layer.shadowColor = UIColor.clearColor.CGColor; t.layer.shadowRadius = 0; t.layer.shadowOpacity = 0.08; t.layer.shadowOffset = CGSizeMake(0, 4);
        UILabel *tl = Lbl(title, F(19, UIFontWeightHeavy), GI(), CGRectMake(16, fr.size.height - 56, fr.size.width - 32, 26)); tl.adjustsFontSizeToFitWidth = YES; tl.minimumScaleFactor = 0.7; [t addSubview:tl];
        UILabel *sl = Lbl(sb, F(11, UIFontWeightSemibold), [GI() colorWithAlphaComponent:0.65], CGRectMake(16, fr.size.height - 29, fr.size.width - 32, 16)); sl.adjustsFontSizeToFitWidth = YES; sl.minimumScaleFactor = 0.7; sl.tag = 7; [t addSubview:sl];
        [t addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:act]];
        UILongPressGestureRecognizer *pr = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(cardPress:)]; pr.minimumPressDuration = 0; pr.cancelsTouchesInView = NO; pr.delegate = self; [t addGestureRecognizer:pr];
        return t;
    };
    UIColor *cPink = [UIColor colorWithWhite:0.17 alpha:1], *cLav = cPink, *cMint = cPink, *cBut = cPink;
    [fv addSubview:tile(cPink, CGRectMake(M, 50, gw, gh), @"photo.on.rectangle.angled", @"Thay ảnh", @"Cả Scene", @selector(startReplace))];
    [fv addSubview:tile(cLav, CGRectMake(M + gw + 10, 50, gw, gh), @"qrcode", @"Nhập QR", @"Hàng loạt", @selector(startBulk))];
    [fv addSubview:tile(cBut, CGRectMake(M, 50 + gh + 10, gw, gh), @"tray.full.fill", @"Thư viện", @"Bộ code đã lưu", @selector(libTapped))];

    // ---- tab Lịch sử
    UIView *hv = [[UIView alloc] initWithFrame:CR]; hv.alpha = 0; hv.hidden = YES; self.historyView = hv; [sh addSubview:hv];
    UITextField *sf = [[UITextField alloc] initWithFrame:CGRectMake(M, 0, CW - 2 * M - 62 - 6 - 70 - 6, 38)];
    sf.backgroundColor = GW(0.12); sf.layer.cornerRadius = 19;
    sf.textColor = GI(); sf.font = F(14, UIFontWeightMedium); sf.tintColor = GI();
    sf.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"Tìm code" attributes:@{NSForegroundColorAttributeName: GW(0.45)}];
    sf.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14, 10)]; sf.leftViewMode = UITextFieldViewModeAlways;
    sf.clearButtonMode = UITextFieldViewModeWhileEditing; sf.returnKeyType = UIReturnKeyDone;
    sf.autocorrectionType = UITextAutocorrectionTypeNo; sf.autocapitalizationType = UITextAutocapitalizationTypeNone; sf.delegate = self;
    [sf addTarget:self action:@selector(histFilter) forControlEvents:UIControlEventEditingChanged];
    self.histSearch = sf; [hv addSubview:sf];
    UIButton *hc = [self actionButton:@"Xóa hết" filled:NO y:0 sel:@selector(histClear)];
    hc.frame = CGRectMake(CW - M - 62, 0, 62, 38); hc.layer.cornerRadius = 19; hc.titleLabel.font = F(12, UIFontWeightBold); [hv addSubview:hc];
    UIButton *hs = [self actionButton:@"Dò ảnh" filled:YES y:0 sel:@selector(scanTapped)];
    hs.frame = CGRectMake(CW - M - 62 - 6 - 70, 0, 70, 38); hs.layer.cornerRadius = 19; hs.titleLabel.font = F(12, UIFontWeightHeavy); [hs setTitleColor:GInk() forState:UIControlStateNormal]; [hv addSubview:hs];
    self.histCount = Lbl(@"", F(11, UIFontWeightMedium), GW(0.6), CGRectMake(M + 6, 44, CW - 2 * M, 14)); [hv addSubview:self.histCount];
    UITableView *tv = [[UITableView alloc] initWithFrame:CGRectMake(M, 62, CW - 2 * M, CH - 66) style:UITableViewStylePlain];
    tv.backgroundColor = GW(0.07); tv.layer.cornerRadius = 20; tv.clipsToBounds = YES;
    tv.separatorColor = GW(0.12); tv.dataSource = self; tv.delegate = self; tv.rowHeight = 58; tv.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.histTable = tv; [hv addSubview:tv];

    // ---- tab Thông tin (cuộn được)
    UIScrollView *iv = [[UIScrollView alloc] initWithFrame:CR]; iv.alpha = 0; iv.hidden = YES; iv.showsVerticalScrollIndicator = NO; iv.alwaysBounceVertical = YES; iv.contentSize = CGSizeMake(CW, 616); self.infoView = iv; [sh addSubview:iv];
    CGFloat cw = CW - 2 * M;
    UILabel *(^sec)(NSString *, CGFloat) = ^UILabel *(NSString *t, CGFloat y) { UILabel *l = Lbl(t, F(12, UIFontWeightHeavy), GI(), CGRectMake(M + 4, y, cw, 14)); [iv addSubview:l]; return l; };
    sec(@"Hồ sơ", 0);
    UIView *ct = [[UIView alloc] initWithFrame:CGRectMake(M, 18, cw, 160)]; ct.backgroundColor = GW(0.10); ct.layer.cornerRadius = 22; [iv addSubview:ct];
    [ct addSubview:Lbl(@"Coder by Ng Hoang Minh Duong", F(15, UIFontWeightHeavy), GI(), CGRectMake(16, 14, cw - 32, 22))];
    [self contactRowIn:ct y:46 icon:@"creditcard.fill" caption:@"VPBANK" value:@"9797710102010"];
    UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(16, 102, cw - 32, 1)]; ln.backgroundColor = GW(0.14); [ct addSubview:ln];
    [self contactRowIn:ct y:104 icon:@"message.fill" caption:@"ZALO LIÊN HỆ" value:@"0399104505"];
    sec(@"Mạng xã hội", 192);
    {
        NSArray *nms = @[@"TikTok", @"Telegram", @"Discord", @"Instagram"], *ics = @[@"music.note", @"paperplane.fill", @"bubble.left.and.bubble.right.fill", @"camera.fill"];
        NSArray *fills = @[cPink, cLav, cMint, cBut]; CGFloat sw = (cw - 30) / 4;
        for (NSUInteger q = 0; q < 4; q++) {
            UIView *t = [[UIView alloc] initWithFrame:CGRectMake(M + q * (sw + 10), 210, sw, 60)]; t.tag = 100 + q;
            t.backgroundColor = fills[q]; t.layer.cornerRadius = 16; t.layer.borderWidth = 0.5; t.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.28].CGColor;
            UILabel *l = Lbl(nms[q], F(10.5, UIFontWeightHeavy), GI(), CGRectMake(2, 23, sw - 4, 14)); l.textAlignment = NSTextAlignmentCenter; l.adjustsFontSizeToFitWidth = YES; l.minimumScaleFactor = 0.6; [t addSubview:l];
            [t addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(socialTapped:)]];
            UILongPressGestureRecognizer *pr = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(cardPress:)]; pr.minimumPressDuration = 0; pr.cancelsTouchesInView = NO; pr.delegate = self; [t addGestureRecognizer:pr];
            [iv addSubview:t];
        }
    }
    sec(@"Cài đặt", 284);
    UIView *(^row)(NSString *, CGFloat, BOOL, SEL) = ^UIView *(NSString *t, CGFloat y, BOOL on, SEL act) {
        UIView *r = [[UIView alloc] initWithFrame:CGRectMake(M, y, cw, 42)]; r.backgroundColor = GW(0.10); r.layer.cornerRadius = 16;
        [r addSubview:Lbl(t, F(13, UIFontWeightBold), GI(), CGRectMake(16, 12, cw - 90, 18))];
        UISwitch *sw = [UISwitch new]; sw.on = on; sw.onTintColor = GI(); sw.transform = CGAffineTransformMakeScale(0.8, 0.8); sw.center = CGPointMake(cw - 36, 21);
        [sw addTarget:self action:act forControlEvents:UIControlEventValueChanged]; [r addSubview:sw]; [iv addSubview:r]; return r;
    };
    row(@"Âm thanh", 302, gSoundOn, @selector(soundSwitched:));
    row(@"Hiện nút nổi", 350, !gHideFab, @selector(fabSwitched:));
    row(@"Luôn sáng", 398, gKeepAwake, @selector(awakeSwitched:));
    row(@"Rung khi xong", 446, gHaptic, @selector(hapticSwitched:));
    sec(@"Công cụ", 498);
    NSArray *tt = @[@"Quét", @"Nhật ký", @"Chụp khung"]; NSArray *ss = @[@"doScan", @"showLog", @"shotFrame"]; CGFloat bw3 = (cw - 16) / 3;
    for (NSUInteger q = 0; q < 3; q++) {
        UIButton *b = [self actionButton:tt[q] filled:q == 0 y:516 sel:NSSelectorFromString(ss[q])];
        b.frame = CGRectMake(M + q * (bw3 + 8), 516, bw3, 36); b.layer.cornerRadius = 18; b.titleLabel.font = F(12, UIFontWeightHeavy); if (q == 0) [b setTitleColor:GInk() forState:UIControlStateNormal]; [iv addSubview:b];
    }

    fab.hidden = gHideFab;
    { UITapGestureRecognizer *t3 = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(threeFingerTap:)]; t3.numberOfTouchesRequired = 3; t3.numberOfTapsRequired = 3; t3.cancelsTouchesInView = NO; t3.delaysTouchesEnded = NO; t3.delegate = self; [w addGestureRecognizer:t3];
      UITapGestureRecognizer *t2 = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(threeFingerTap:)]; t2.numberOfTouchesRequired = 3; t2.numberOfTapsRequired = 2; t2.cancelsTouchesInView = NO; t2.delaysTouchesEnded = NO; t2.delegate = self; [t2 requireGestureRecognizerToFail:t3]; [w addGestureRecognizer:t2]; }
    [w addSubview:ov]; [w bringSubviewToFront:fab];
}

- (UIButton *)tabButton:(NSString *)t icon:(NSString *)i x:(CGFloat)x w:(CGFloat)w tag:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(x, 3, w, 28); b.tag = tag;
    [b setTitle:t forState:UIControlStateNormal];
    b.titleLabel.font = F(14, UIFontWeightSemibold); b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
    [b addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self paintTab:b selected:tag == 0];
    return b;
}
- (void)paintTab:(UIButton *)b selected:(BOOL)s {
    UIColor *c = s ? GI() : GW(0.45);
    [b setTitleColor:c forState:UIControlStateNormal]; b.tintColor = c;
}
- (UIButton *)actionButton:(NSString *)t filled:(BOOL)f y:(CGFloat)y sel:(SEL)s {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(16, y, self.W - 32, 50); b.layer.cornerRadius = 25;
    b.titleLabel.font = F(15.5, UIFontWeightBold);
    [b setTitle:t forState:UIControlStateNormal];
    if (f) { b.backgroundColor = GI(); [b setTitleColor:GInk() forState:UIControlStateNormal]; Glow(b.layer, 10, 0.4); }
    else { b.backgroundColor = GW(0.06); b.layer.borderWidth = 1; b.layer.borderColor = GW(0.3).CGColor; [b setTitleColor:GI() forState:UIControlStateNormal]; }
    [b addTarget:self action:s forControlEvents:UIControlEventTouchUpInside];
    return b;
}
- (void)tabTapped:(UIButton *)b {
    Tap(); NSInteger k = b.tag; [self refreshInfo]; [self refreshHistory]; [self.sheet endEditing:YES];
    NSArray *views = @[self.featuresView, self.historyView, self.infoView];
    NSArray *tabs = @[self.tabA, self.tabC, self.tabB];
    for (UIView *v in views) v.hidden = NO;
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.4 options:0 animations:^{
        CGRect f = self.segThumb.frame; f.origin.x = 3 + (k == 2 ? 1 : k) * f.size.width; self.segThumb.frame = f;
        for (NSInteger i = 0; i < 3; i++) { [self paintTab:tabs[i] selected:i == k]; ((UIView *)views[i]).alpha = (i == k) ? 1 : 0; }
    } completion:^(BOOL f) { for (NSInteger i = 0; i < 3; i++) ((UIView *)views[i]).hidden = (i != k); }];
}
- (void)refreshInfo {
    UIViewController *root = KeyWindow().rootViewController;
    BOOL open = FindVC(NSClassFromString(@"MultiLayerNavController"), root, 0) || FindVC(NSClassFromString(@"MultiLayerWizVC"), root, 0);
    self.hookLbl.text = !gSetupHooked ? @"Chưa thấy hook thay ảnh" : (open ? @"Multi-Layer đang mở" : @"Chưa mở Multi-Layer");
    self.countLbl.text = [NSString stringWithFormat:@"Đã thay %lu layer", (unsigned long)gTotalReplaced]; self.countLbl.adjustsFontSizeToFitWidth = YES; self.countLbl.minimumScaleFactor = 0.7;
}
- (void)sheetRipple:(UITapGestureRecognizer *)g { if (g.state == UIGestureRecognizerStateEnded) Ripple(self.sheet, [g locationInView:self.sheet]); }
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b { return YES; }
- (void)openSheet {
    NativeMenu(); return;
    Tap(); [self refreshInfo];
    UIView *w = self.overlay.superview; self.overlay.hidden = NO; [w bringSubviewToFront:self.overlay];
    if (gSheetPlaced) { CGRect f = self.sheet.frame; f.origin = gSheetOrigin; self.sheet.frame = f; }
    self.sheet.alpha = 0; self.sheet.transform = CGAffineTransformMakeScale(0.9, 0.9);
    [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.6 options:0 animations:^{ self.sheet.alpha = 1; self.sheet.transform = CGAffineTransformIdentity; } completion:nil];
    self.fab.hidden = YES; StartParallax();
}
- (void)dragSheet:(UIPanGestureRecognizer *)g {
    UIView *w = self.overlay.superview; if (!w) return;
    CGPoint t = [g translationInView:w]; [g setTranslation:CGPointZero inView:w];
    CGSize sz = self.sheet.bounds.size; CGPoint c = self.sheet.center; c.x += t.x; c.y += t.y;
    c.x = MAX(0, MIN(w.bounds.size.width, c.x)); c.y = MAX(w.safeAreaInsets.top + sz.height / 2, MIN(w.bounds.size.height - 40 + sz.height / 2 - sz.height, c.y)); if (c.y < w.safeAreaInsets.top + 30) c.y = w.safeAreaInsets.top + 30;
    self.sheet.center = c; gSheetOrigin = CGPointMake(c.x - sz.width / 2, c.y - sz.height / 2); gSheetPlaced = YES;
    if (g.state == UIGestureRecognizerStateBegan) [UIView animateWithDuration:0.15 animations:^{ self.sheet.transform = CGAffineTransformMakeScale(1.02, 1.02); }];
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.7 initialSpringVelocity:0.5 options:0 animations:^{ self.sheet.transform = CGAffineTransformIdentity; } completion:nil];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
    if (g == gSheetPan) return [t locationInView:self.sheet].y < 70;
    return YES;
}
- (void)closeSheetThen:(void (^)(void))done {
    UIView *w = self.overlay.superview;
    [UIView animateWithDuration:0.28 animations:^{ self.sheet.alpha = 0; self.sheet.transform = CGAffineTransformMakeScale(0.92, 0.92); } completion:^(BOOL f) { self.sheet.transform = CGAffineTransformIdentity; self.sheet.alpha = 1; self.overlay.hidden = YES; self.fab.hidden = gHideFab || gTempHide; StopParallax(); [w bringSubviewToFront:self.fab]; if (done) done(); }];
}
- (void)closeSheet { Tap(); [self closeSheetThen:nil]; }
- (void)holdMenu:(UILongPressGestureRecognizer *)g { if (g.state == UIGestureRecognizerStateBegan) { Tap(); NDMenuShow(); } }
- (void)fabHold:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    Tap(); if (FindWiz()) StartReplace(); else QuickToast(@"Mở Multi-Layer rồi giữ nút hình mặt cười");
}
- (void)dragFab:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.fab.superview];
    UIView *sp = self.fab.superview; CGFloat cx = MAX(32, MIN(sp.bounds.size.width - 32, self.fab.center.x + t.x)), cy = MAX(50, MIN(sp.bounds.size.height - 50, self.fab.center.y + t.y));
    self.fab.center = CGPointMake(cx, cy);
    [g setTranslation:CGPointZero inView:self.fab.superview];
    if (g.state == UIGestureRecognizerStateEnded) { NSUserDefaults *ud = [NSUserDefaults standardUserDefaults]; [ud setDouble:cx forKey:@"ngduong.fabx"]; [ud setDouble:cy forKey:@"ngduong.faby"]; }
}

#pragma mark flow
- (void)startReplace { Tap(); [self closeSheetThen:^{ StartReplace(); }]; }
- (void)libTapped { Tap(); [self closeSheetThen:^{ LibOpen(); }]; }
- (void)startBulk { Tap(); [self closeSheetThen:^{ BulkBegin(); }]; }
- (void)threeFingerTap:(UITapGestureRecognizer *)g {
    return; // nút V luôn hiện, không còn ẩn bằng 3 ngón
    if (g.state != UIGestureRecognizerStateEnded || gIntro || gCover) return;
    if (g.numberOfTapsRequired == 2) {            // 3 ngón chạm 2 lần: ẩn menu
        gTempHide = YES; if (!self.overlay.hidden) [self closeSheetThen:nil]; self.fab.hidden = YES;
        QuickToast(@"Đã ẩn menu · 3 ngón chạm 3 lần để hiện");
    } else {                                      // 3 ngón chạm 3 lần: hiện lại
        gTempHide = NO; self.fab.hidden = gHideFab; if (gHideFab && self.overlay.hidden) [self openSheet];
    }
}
- (void)socialTapped:(UITapGestureRecognizer *)g {
    Tap();
    NSArray *urls = @[@"https://www.tiktok.com/@painuzz?_r=1&_t=ZS-9BW6CqKnmL7", @"https://t.me/ngmduonf", @"https://discord.gg/bs4peSvA", @"https://www.instagram.com/wwnguyenminh?avpt=eTNuZGt3ankzcnB6&utm_source=qr"];
    NSInteger i = g.view.tag - 100; if (i < 0 || i >= (NSInteger)urls.count) return;
    NSURL *u = [NSURL URLWithString:urls[i]]; if (!u) return;
    [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
}
- (void)soundSwitched:(UISwitch *)sw { gSoundOn = sw.on; SettingsSave(); if (gSoundOn) Tap(); }
- (void)awakeSwitched:(UISwitch *)sw { gKeepAwake = sw.on; SettingsSave(); [UIApplication sharedApplication].idleTimerDisabled = gKeepAwake; Tap(); }
- (void)hapticSwitched:(UISwitch *)sw { gHaptic = sw.on; SettingsSave(); Tap(); if (gHaptic) { UINotificationFeedbackGenerator *g = [UINotificationFeedbackGenerator new]; [g notificationOccurred:UINotificationFeedbackTypeSuccess]; } }
- (void)shotFrame {
    // chụp khung hình đang xem của app (ẩn menu tool), mở bảng chia sẻ để lưu ảnh
    UIWindow *w = KeyWindow(); if (!w) return;
    BOOL ho = self.overlay.hidden, hf = self.fab.hidden; self.overlay.hidden = YES; self.fab.hidden = YES; if (gProg) gProg.hidden = YES;
    After(0.15, ^{
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:w.bounds.size];
        UIImage *im = [r imageWithActions:^(UIGraphicsImageRendererContext *c) { [w drawViewHierarchyInRect:w.bounds afterScreenUpdates:YES]; }];
        self.overlay.hidden = ho; self.fab.hidden = hf; if (gProg) gProg.hidden = NO;
        UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[im] applicationActivities:nil];
        av.popoverPresentationController.sourceView = w; av.popoverPresentationController.sourceRect = CGRectMake(w.bounds.size.width / 2, w.bounds.size.height / 2, 1, 1);
        [TopVC() presentViewController:av animated:YES completion:nil];
    });
}
- (void)fabSwitched:(UISwitch *)sw { gHideFab = !sw.on; SettingsSave(); [self toast:gHideFab ? @"Đã ẩn nút nổi · 3 ngón chạm 3 lần để mở menu" : @"Đã hiện nút nổi"]; }
- (void)soundTapped {
    gSoundOn = !gSoundOn; SettingsSave(); if (gSoundOn) Tap();
    [gSndBtn setTitle:gSoundOn ? @"Âm thanh: bật" : @"Âm thanh: tắt" forState:UIControlStateNormal]; [self toast:gSoundOn ? @"Đã bật âm thanh" : @"Đã tắt âm thanh"];
}
- (void)fabTapped {
    Tap(); gHideFab = !gHideFab; SettingsSave();
    [gFabBtn setTitle:gHideFab ? @"Nút sao: ẩn" : @"Nút sao: hiện" forState:UIControlStateNormal];
    [self toast:gHideFab ? @"Đã ẩn nút sao · chạm 3 ngón 2 lần để mở menu" : @"Đã hiện nút sao"];
}
- (void)copyCodes {
    Tap(); if (!gHist.count) { [self toast:@"Chưa có code nào"]; return; }
    NSMutableArray *a = [NSMutableArray array]; for (NSDictionary *e in gHist) if ([e[@"code"] length]) [a addObject:e[@"code"]];
    UIPasteboard.generalPasteboard.string = [a componentsJoinedByString:@"\n"]; [self toast:[NSString stringWithFormat:@"Đã chép %lu code", (unsigned long)a.count]];
}
- (void)cardPress:(UILongPressGestureRecognizer *)g {
    UIView *c = g.view; if (!c) return;
    if (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged) {
        CGPoint p = [g locationInView:c]; CATransform3D t = CATransform3DIdentity; t.m34 = -1.0 / 520;
        t = CATransform3DRotate(t, (p.y / c.bounds.size.height - 0.5) * -0.30, 1, 0, 0); t = CATransform3DRotate(t, (p.x / c.bounds.size.width - 0.5) * 0.30, 0, 1, 0); t = CATransform3DScale(t, 0.97, 0.97, 1);
        [UIView animateWithDuration:0.12 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{ c.layer.transform = t; } completion:nil];
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.5 initialSpringVelocity:0.8 options:UIViewAnimationOptionAllowUserInteraction animations:^{ c.layer.transform = CATransform3DIdentity; } completion:nil];
    }
}
- (void)fpsTapped {
    Tap(); gWantFPS = gWantFPS == 0 ? 120 : (gWantFPS == 120 ? 144 : 0);
    gFpsLbl.text = gWantFPS ? [NSString stringWithFormat:@"%d fps", gWantFPS] : @"Theo dự án";
    [self toast:gWantFPS ? [NSString stringWithFormat:@"Xuất video %d fps", gWantFPS] : @"Xuất video theo fps của dự án"]; [self refreshInfo];
}
- (void)scanTapped { Tap(); [self closeSheetThen:^{ ScanBegin(); }]; }
- (void)openHistTab { [self tabTapped:self.tabC]; }

#pragma mark history UI
- (void)toast:(NSString *)msg {
    UILabel *t = Lbl(msg, F(13, UIFontWeightBold), GInk(), CGRectZero);
    t.textAlignment = NSTextAlignmentCenter; t.backgroundColor = GI(); t.layer.cornerRadius = 15; t.clipsToBounds = YES;
    t.frame = CGRectMake(self.sheet.bounds.size.width / 2 - 70, 84, 140, 30); t.alpha = 0; [self.sheet addSubview:t];
    [UIView animateWithDuration:0.2 animations:^{ t.alpha = 1; } completion:^(BOOL f) {
        [UIView animateWithDuration:0.3 delay:1.0 options:0 animations:^{ t.alpha = 0; } completion:^(BOOL f2) { [t removeFromSuperview]; }];
    }];
}
- (void)refreshHistory {
    HistLoad();
    NSString *q = [[(self.histSearch.text ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] lowercaseString];
    NSMutableArray *r = [NSMutableArray array];
    for (NSDictionary *e in gHist) if (!q.length || [[e[@"code"] lowercaseString] containsString:q]) [r addObject:e];
    self.histData = r;
    self.histCount.text = q.length ? [NSString stringWithFormat:@"Tìm thấy %lu / %lu code", (unsigned long)r.count, (unsigned long)gHist.count]
                                   : [NSString stringWithFormat:@"%lu code đã nhập · chạm để xem ảnh · vuốt trái để xóa", (unsigned long)gHist.count];
    [self.histTable reloadData];
}
- (void)histFilter { [self refreshHistory]; }
- (void)histClear {
    Tap(); if (!gHist.count) return;
    ConfirmPopup(@"Xóa lịch sử code", @"Xóa toàn bộ code đã nhập? Sau khi xóa, tool không còn nhận ra code trùng.", @"Xóa hết", ^{
        for (NSDictionary *e in gHist) ImgRemove(e[@"code"]);
        [gHist removeAllObjects]; HistSave(); [self refreshHistory];
    });
}
- (BOOL)textFieldShouldReturn:(UITextField *)tf { [tf resignFirstResponder]; return YES; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)self.histData.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"h"];
    if (!c) {
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"h"];
        c.backgroundColor = UIColor.clearColor;
        c.textLabel.textColor = GI(); c.textLabel.font = [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightBold]; c.textLabel.adjustsFontSizeToFitWidth = YES; c.textLabel.minimumScaleFactor = 0.6;
        c.detailTextLabel.textColor = GW(0.55); c.detailTextLabel.font = F(12, UIFontWeightRegular);
        UIView *sel = [UIView new]; sel.backgroundColor = GW(0.12); c.selectedBackgroundView = sel;
        UIImageView *ic = [[UIImageView alloc] initWithImage:Sym(@"doc.on.doc", 14)]; ic.tintColor = GW(0.7); c.accessoryView = ic;
    }
    static NSDateFormatter *df; if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"dd/MM HH:mm"; }
    NSDictionary *e = self.histData[ip.row];
    c.textLabel.text = e[@"code"];
    UIImage *th = [UIImage imageWithContentsOfFile:ThumbPath(e[@"code"])];
    c.imageView.image = th ?: Sym(@"qrcode", 26); c.imageView.tintColor = GW(0.6);
    c.imageView.layer.cornerRadius = 8; c.imageView.clipsToBounds = YES;
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@%@  ·  %@ lần  ·  Scene %@", [e[@"out"] boolValue] ? @"TẠO · " : @"", [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:[e[@"ts"] doubleValue]]], e[@"n"], e[@"scene"]];
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    Tap(); [t deselectRowAtIndexPath:ip animated:YES];
    ShowQRPreview(self.histData[ip.row]);
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return YES; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete) return;
    ImgRemove(self.histData[ip.row][@"code"]); [gHist removeObject:self.histData[ip.row]]; HistSave(); [self refreshHistory];
}
- (void)popupIcon:(NSString *)icon title:(NSString *)title big:(NSString *)big caption:(NSString *)cap lines:(NSArray *)lines {
    NSMutableArray *parts = [NSMutableArray array];
    if (big.length) [parts addObject:cap.length ? [NSString stringWithFormat:@"%@ %@", big, cap] : big];
    [parts addObjectsFromArray:lines ?: @[]];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:[parts componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xong" style:UIAlertActionStyleDefault handler:nil]];
    NDShowAlert(ac);
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
}
- (void)dismissPopup:(UIButton *)b {
    UIView *dim = b.superview.superview; Tap();
    [UIView animateWithDuration:0.22 animations:^{ dim.alpha = 0; } completion:^(BOOL f) { [dim removeFromSuperview]; }];
}
- (void)contactRowIn:(UIView *)card y:(CGFloat)y icon:(NSString *)icon caption:(NSString *)cap value:(NSString *)val {
    CGFloat w = card.bounds.size.width;
    [card addSubview:Lbl(cap, F(10.5, UIFontWeightHeavy), GW(0.5), CGRectMake(18, y + 6, w - 90, 14))];
    [card addSubview:Lbl(val, F(17, UIFontWeightBold), GI(), CGRectMake(18, y + 21, w - 90, 22))];
    UIButton *cp = [UIButton buttonWithType:UIButtonTypeSystem];
    cp.frame = CGRectMake(w - 62, y + 3, 44, 42); cp.backgroundColor = GW(0.1); cp.layer.cornerRadius = 14;
    cp.layer.borderWidth = 1; cp.layer.borderColor = GW(0.2).CGColor;
    [cp setTitle:@"Chép" forState:UIControlStateNormal]; [cp setTitleColor:GI() forState:UIControlStateNormal]; cp.titleLabel.font = F(12, UIFontWeightHeavy);
    cp.accessibilityValue = val;
    [cp addTarget:self action:@selector(copyTapped:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:cp];
}
- (void)copyTapped:(UIButton *)b {
    Tap(); UIPasteboard.generalPasteboard.string = b.accessibilityValue;
    UILabel *t = Lbl(@"Đã sao chép", F(13, UIFontWeightBold), GInk(), CGRectZero);
    t.textAlignment = NSTextAlignmentCenter; t.backgroundColor = GI(); t.layer.cornerRadius = 15; t.clipsToBounds = YES;
    t.frame = CGRectMake(self.sheet.bounds.size.width / 2 - 60, 84, 120, 30); t.alpha = 0; [self.sheet addSubview:t];
    [UIView animateWithDuration:0.2 animations:^{ t.alpha = 1; } completion:^(BOOL f) {
        [UIView animateWithDuration:0.3 delay:1.0 options:0 animations:^{ t.alpha = 0; } completion:^(BOOL f2) { [t removeFromSuperview]; }];
    }];
}
- (void)doScan {
    Tap();
    [ScanClasses() writeToFile:LogPath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
    UIActivityViewController *a = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:LogPath()]] applicationActivities:nil];
    a.popoverPresentationController.sourceView = self.sheet;
    [TopVC() presentViewController:a animated:YES completion:nil];
}
- (void)showLog { Tap(); ShowLogGlass(); }
@end


#pragma mark - Bulk QR orchestration
static void PresentPicker(NSInteger limit, int mode, BOOL ordered) {
    Class pc = NSClassFromString(@"PHPickerViewController"), cc = NSClassFromString(@"PHPickerConfiguration");
    if (!pc || !cc) { [[NDUI shared] popupIcon:@"exclamationmark" title:@"Cần iOS 14 trở lên" big:nil caption:nil lines:@[@"Bộ chọn nhiều ảnh chỉ có từ iOS 14."]]; return; }
    PHPickerConfiguration *cfg = [[cc alloc] init];
    cfg.filter = [PHPickerFilter imagesFilter]; cfg.selectionLimit = limit; gPickMode = mode;
    if (ordered) { SEL ss = NSSelectorFromString(@"setSelection:"); if ([cfg respondsToSelector:ss]) ((void (*)(id, SEL, NSInteger))objc_msgSend)(cfg, ss, 1); }
    PHPickerViewController *p = [[pc alloc] initWithConfiguration:cfg];
    gPickQR = [NDPickQR new]; p.delegate = gPickQR;
    [TopVC() presentViewController:p animated:YES completion:nil];
}
static UIView *gProg; static UILabel *gProgLbl;
static UIView *gIntro;
static const BOOL kFastNoAnim = NO; // tắt animation của app trong lúc chạy hàng loạt để nhanh hơn
#pragma mark Màn che (ẩn màn chờ "Đang tạo Xem trước…" của app)
static UIView *gCover; static UILabel *gCoverSub; static UIView *gCoverFill;
static const CGFloat kCoverBarW = 200;
static void CoverFrac(CGFloat f) {
    if (!gCoverFill) return;
    CGRect r = gCoverFill.frame; r.size.width = kCoverBarW * MAX((CGFloat)0, MIN((CGFloat)1, f)); gCoverFill.frame = r;
}
static void CoverShow(BOOL on) {
    if (on) return; // đã bỏ màn che: để thấy app chạy thật
    if (!on) { [gCover removeFromSuperview]; gCover = nil; gCoverSub = nil; gCoverFill = nil; return; }
    UIWindow *w = KeyWindow(); if (!w || gCover) return;
    CGFloat W2 = w.bounds.size.width, H2 = w.bounds.size.height, cy = H2 / 2 - 70;
    UIView *v = [[UIView alloc] initWithFrame:w.bounds]; v.userInteractionEnabled = YES;
    v.backgroundColor = [UIColor colorWithRed:1.0 green:0.90 blue:0.95 alpha:1];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    CAGradientLayer *bg = [CAGradientLayer layer]; bg.frame = w.bounds;
    bg.colors = @[(id)[UIColor colorWithRed:1.0 green:0.93 blue:0.97 alpha:1].CGColor, (id)[UIColor colorWithRed:0.99 green:0.78 blue:0.90 alpha:1].CGColor];
    [v.layer addSublayer:bg];
    UIImage *pk = PolkaImage();
    if (pk) { UIView *dots = [[UIView alloc] initWithFrame:w.bounds]; dots.backgroundColor = [UIColor colorWithPatternImage:pk]; dots.alpha = 0.5; dots.userInteractionEnabled = NO; [v addSubview:dots]; }
    // sao + tim nhỏ bay lên
    NSArray *em = @[@"✦", @"♥", @"✧", @"♡", @"★"];
    for (int i = 0; i < 9; i++) {
        UILabel *e = Lbl(em[i % em.count], F(14 + (i % 3) * 5, UIFontWeightHeavy), (i % 2) ? Pink() : [Plum() colorWithAlphaComponent:0.45], CGRectMake(20 + (W2 - 60) * (i / 9.0), H2 * 0.78, 28, 28));
        e.alpha = 0; [v addSubview:e];
        CABasicAnimation *up = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; up.fromValue = @0; up.toValue = @(-H2 * 0.7); up.duration = 5 + (i % 4); up.repeatCount = HUGE_VALF; up.beginTime = CACurrentMediaTime() + i * 0.6;
        CABasicAnimation *fd = [CABasicAnimation animationWithKeyPath:@"opacity"]; fd.fromValue = @0.9; fd.toValue = @0; fd.duration = up.duration; fd.repeatCount = HUGE_VALF; fd.beginTime = up.beginTime;
        [e.layer addAnimation:up forKey:@"u"]; [e.layer addAnimation:fd forKey:@"f"]; e.layer.opacity = 0;
    }
    UIView *mc = MascotView(120); mc.frame = CGRectMake(W2 / 2 - 60, cy - 60, 120, 120); [v addSubview:mc];
    CABasicAnimation *bo = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"]; bo.fromValue = @0; bo.toValue = @(-16); bo.duration = 0.45; bo.autoreverses = YES; bo.repeatCount = HUGE_VALF;
    bo.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]; [mc.layer addAnimation:bo forKey:@"b"];
    CABasicAnimation *sq = [CABasicAnimation animationWithKeyPath:@"transform.scale.x"]; sq.fromValue = @1.0; sq.toValue = @1.06; sq.duration = 0.45; sq.autoreverses = YES; sq.repeatCount = HUGE_VALF; [mc.layer addAnimation:sq forKey:@"q"];
    UILabel *t = Lbl(@"Đang làm hàng loạt nè ♡", F(20, UIFontWeightHeavy), Plum(), CGRectMake(0, cy + 84, W2, 28)); t.textAlignment = NSTextAlignmentCenter; [v addSubview:t];
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake((W2 - kCoverBarW) / 2, cy + 128, kCoverBarW, 12)]; bar.backgroundColor = [UIColor colorWithWhite:1 alpha:0.85]; bar.layer.cornerRadius = 6; bar.layer.borderWidth = 2; bar.layer.borderColor = Pink().CGColor; bar.clipsToBounds = YES; [v addSubview:bar];
    UIView *fill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 12)]; fill.backgroundColor = Pink(); fill.layer.cornerRadius = 6; [bar addSubview:fill]; gCoverFill = fill;
    UILabel *sub = Lbl(@"", F(14, UIFontWeightSemibold), [Plum() colorWithAlphaComponent:0.8], CGRectMake(24, cy + 150, W2 - 48, 60)); sub.numberOfLines = 3; sub.textAlignment = NSTextAlignmentCenter; [v addSubview:sub]; gCoverSub = sub;
    UILabel *ft = Lbl(@"App đang được ẩn · tạo xong là tự lưu ✿", F(12, UIFontWeightMedium), [Plum() colorWithAlphaComponent:0.5], CGRectMake(0, H2 - w.safeAreaInsets.bottom - 40, W2, 16)); ft.textAlignment = NSTextAlignmentCenter; [v addSubview:ft];
    [w addSubview:v]; gCover = v;
}
static void SetProg(NSString *t) { }   // đã bỏ thanh tiến trình
static UIViewController *FindWiz(void) {
    UIViewController *v = FindVC(NSClassFromString(@"MultiLayerWizEffectVC"), KeyWindow().rootViewController, 0);
    return (v && v.isViewLoaded && v.view.window) ? v : nil;
}
static int gGoRetry;
static void GoToScene(id rev, long long target, int guard, void (^done)(BOOL)) {
    long long cur = Num(rev, @"sceneIndex");
    if (cur == target) { done(YES); return; }
    if (guard > 150 || gBulkCancel) { done(NO); return; }
    if (guard == 0 && !gSceneWaited && SceneGap() > 0.001) { gSceneWaited = YES; After(SceneGap(), ^{ GoToScene(rev, target, 0, done); }); return; }   // chờ trước khi đổi Scene
    gSceneWaited = NO;
    SEL s = NSSelectorFromString(cur < target ? @"seekToNextScene" : @"seekToPreviousScene");
    if (![rev respondsToSelector:s]) { done(NO); return; }
    ((void (*)(id, SEL))objc_msgSend)(rev, s);
    WaitFor(^BOOL{ return Num(rev, @"sceneIndex") != cur; }, gGoRetry == 0 ? 0.9 : 2.5, ^(BOOL ok) {
        if (!ok) {
            // app chưa kịp nhận lệnh chuyển Scene (đang bận) -> thử lại vài lần trước khi bỏ cuộc
            if (gGoRetry < 8 && !gBulkCancel) { gGoRetry++; Log([NSString stringWithFormat:@"[scene] chưa chuyển được (Scene %lld -> %lld), thử lại lần %d", cur + 1, target + 1, gGoRetry]); After(0.06, ^{ GoToScene(rev, target, guard, done); }); return; }
            gGoRetry = 0; done(NO); return;
        }
        gGoRetry = 0;
        // nghỉ nhẹ sau mỗi bước: app hay bỏ lệnh chuyển Scene khi bị gửi dồn dập, và cần kịp nạp xong Scene mới
        After(0.06, ^{ GoToScene(rev, target, guard + 1, done); });
    });
}
static void OpenWiz(id rev, void (^done)(id wiz)) {
    ((void (*)(id, SEL))objc_msgSend)(rev, NSSelectorFromString(@"showMultiLayer"));
    WaitFor(^BOOL{ return FindWiz() != nil; }, 8.0, ^(BOOL ok) {
        if (!ok) { done(nil); return; }
        WaitFor(^BOOL{ UIViewController *w0 = FindWiz(); return w0 && FindEngine(w0) != nil; }, 0.6, ^(BOOL e) { After(0.03, ^{ done(FindWiz()); }); });
    });
}
static NSString *BtnTitle(UIButton *b) {
    NSString *t = [b titleForState:UIControlStateNormal];
    if (!t.length) t = b.currentAttributedTitle.string;
    if (!t.length) t = b.titleLabel.text;
    if (!t.length) t = b.accessibilityLabel;
    return [(t ?: @"") precomposedStringWithCanonicalMapping].lowercaseString;
}
static UIButton *FindBtn(UIView *v, NSString *key, BOOL exact, int d) {
    if (!v || d > 18) return nil;
    if ([v isKindOfClass:[UIButton class]] && !v.hidden && v.alpha > 0.1 && v.window && v.bounds.size.width > 0) {
        UIButton *b = (UIButton *)v; NSString *t = BtnTitle(b);
        if (t.length && b.enabled && (exact ? [t isEqualToString:key] : [t hasPrefix:key])) return b;
    }
    for (UIView *sv in v.subviews) { UIButton *r = FindBtn(sv, key, exact, d + 1); if (r) return r; }
    return nil;
}
static UIView *FindViewOfClass(UIView *v, Class c, int d) {
    if (!v || !c || d > 20) return nil;
    if ([v isKindOfClass:c]) return v;
    for (UIView *sv in v.subviews) { UIView *r = FindViewOfClass(sv, c, d + 1); if (r) return r; }
    return nil;
}
static void DumpUI(UIView *v, int d, NSMutableString *out) {
    if (!v || d > 14 || out.length > 1800) return;
    NSString *t = nil;
    if ([v isKindOfClass:[UIButton class]]) t = BtnTitle((UIButton *)v);
    else if ([v isKindOfClass:[UILabel class]]) t = ((UILabel *)v).text;
    else if ([v isKindOfClass:[UIToolbar class]]) { NSMutableArray *a = [NSMutableArray array]; for (UIBarButtonItem *b in ((UIToolbar *)v).items) [a addObject:b.title ?: @"-"]; t = [a componentsJoinedByString:@"|"]; }
    if (t.length || [v isKindOfClass:[UIControl class]]) [out appendFormat:@"  %@ \"%@\"\n", NSStringFromClass([v class]), t ?: @""];
    for (UIView *sv in v.subviews) DumpUI(sv, d + 1, out);
}
static BOOL TapBarItem(UIView *v, NSString *key, int d) {
    if (!v || d > 20) return NO;
    NSMutableArray *items = [NSMutableArray array];
    if ([v isKindOfClass:[UIToolbar class]]) [items addObjectsFromArray:((UIToolbar *)v).items ?: @[]];
    if ([v isKindOfClass:[UINavigationBar class]]) {
        UINavigationItem *ni = ((UINavigationBar *)v).topItem;
        [items addObjectsFromArray:ni.leftBarButtonItems ?: @[]]; [items addObjectsFromArray:ni.rightBarButtonItems ?: @[]];
    }
    for (UIBarButtonItem *b in items) {
        NSString *t = [(b.title ?: @"") precomposedStringWithCanonicalMapping].lowercaseString;
        if ([t hasPrefix:key] && b.enabled && b.action && b.target) { [UIApplication.sharedApplication sendAction:b.action to:b.target from:b forEvent:nil]; return YES; }
    }
    for (UIView *sv in v.subviews) if (TapBarItem(sv, key, d + 1)) return YES;
    return NO;
}
// save=YES: gọi hành động của nút "Tạo" (create), đợi app tạo Xem trước rồi tự bấm "Hoàn tất"
static void CloseWiz(id wiz, BOOL save, void (^done)(BOOL)) {
    if (save) {
        SEL cr = NSSelectorFromString(@"create");
        UIButton *tb = [wiz respondsToSelector:cr] ? nil : FindBtn(((UIViewController *)wiz).view, @"tạo", YES, 0);
        if ([wiz respondsToSelector:cr]) { Log(@"[bulk] gọi create (nút Tạo)"); ((void (*)(id, SEL))objc_msgSend)(wiz, cr); }
        else if (tb) { Log(@"[bulk] bấm nút Tạo"); [tb sendActionsForControlEvents:UIControlEventTouchUpInside]; }
        else { Log(@"[bulk] không có create/Tạo, gọi close"); ((void (*)(id, SEL))objc_msgSend)(wiz, NSSelectorFromString(@"close")); }
    } else if ([wiz respondsToSelector:NSSelectorFromString(@"cancel")]) ((void (*)(id, SEL))objc_msgSend)(wiz, NSSelectorFromString(@"cancel"));
    __block CFAbsoluteTime lastTap = 0; static BOOL dumped = NO;
    WaitFor(^BOOL{
        if (FindWiz() == nil) return YES;
        if (save && lastTap > 0 && CFAbsoluteTimeGetCurrent() - lastTap > 0.5) { Log(@"[bulk] đã bấm Hoàn, không chờ video tạo xong, đi tiếp"); return YES; }
        if (save && CFAbsoluteTimeGetCurrent() - lastTap > 0.3) {
            UIView *pp = FindViewOfClass(KeyWindow(), NSClassFromString(@"PreviewPlayer"), 0);
            if (pp && !dumped) { dumped = YES; NSMutableString *o = [NSMutableString string]; DumpUI(pp.superview ?: pp, 0, o); Log([NSString stringWithFormat:@"[bulk] màn xem trước:\n%@", o]); }
            UIButton *hb = FindBtn(KeyWindow(), @"hoàn", NO, 0);
            if (hb) { lastTap = CFAbsoluteTimeGetCurrent(); Log([NSString stringWithFormat:@"[bulk] bấm %@", BtnTitle(hb)]); [hb sendActionsForControlEvents:UIControlEventTouchUpInside]; }
            else if (pp && TapBarItem(KeyWindow(), @"hoàn", 0)) { lastTap = CFAbsoluteTimeGetCurrent(); Log(@"[bulk] bấm Hoàn (bar item)"); }
        }
        return NO;
    }, 90.0, ^(BOOL ok) { if (!ok) Log(@"[bulk] hết giờ chờ Hoàn tất"); After(0.03, ^{ done(ok); }); });
}
static void DismissPicker(void) {
    UIViewController *p = FindVC(NSClassFromString(@"Video_Star.AssetPickerNavigationController"), KeyWindow().rootViewController, 0);
    if (!p) { UIViewController *t = TopVC(); if ([NSStringFromClass([t class]) containsString:@"AssetPicker"]) p = t; }
    if (p) [p dismissViewControllerAnimated:NO completion:nil];
}
static void TryEntry(id mgr, NSArray *entries, NSUInteger idx, NSData *img, NSString *code, void (^done)(BOOL, NSString *)) {
    if (idx >= entries.count) { done(NO, @"không mở được bộ chọn QR của app"); return; }
    SEL e = NSSelectorFromString(entries[idx]);
    if (![mgr respondsToSelector:e]) { TryEntry(mgr, entries, idx + 1, img, code, done); return; }
    ((void (*)(id, SEL))objc_msgSend)(mgr, e);
    WaitFor(^BOOL{ return gPickedQR != nil; }, 1.5, ^(BOOL ok) {
        if (!ok) { TryEntry(mgr, entries, idx + 1, img, code, done); return; }
        After(0.03, ^{
            DismissPicker();
            const char *sg = BlockSig(gPickedQR);
            NSMethodSignature *ms = sg ? [NSMethodSignature signatureWithObjCTypes:sg] : nil;
            Log([NSString stringWithFormat:@"[bulk] pickedQR sig=%s args=%lu code=%@", sg ? sg : "?", (unsigned long)ms.numberOfArguments, code]);
            @try {
                if (ms.numberOfArguments == 3) { void (^b)(id, id) = gPickedQR; b(code, img); }
                else if (ms.numberOfArguments == 2) { void (^b)(id) = gPickedQR; b(img); }
                else { done(NO, [NSString stringWithFormat:@"chữ ký pickedQR lạ: %s", sg ? sg : "?"]); return; }
            } @catch (NSException *ex) {
                Log([NSString stringWithFormat:@"[bulk] pickedQR lỗi: %@", ex]); done(NO, @"pickedQR lỗi"); return;
            }
            WaitFor(^BOOL{ return gBulkDone; }, 12.0, ^(BOOL ok3) {
                DismissPicker();
                After(0.03, ^{ done(ok3, ok3 ? nil : @"app không nạp xong QR (ảnh có thể không phải QR Video Star)"); });
            });
        });
    });
}
static void ImportOneSlow(id wiz, NSData *img, NSString *code, void (^done)(BOOL ok, NSString *why)) {
    gBulkWiz = wiz; gBulkDone = NO; gPickedQR = nil; gLastImg = img; gLastImgCode = code;
    void (^go)(void) = ^{
        id mgr = gMgr;
        SEL dis = NSSelectorFromString(@"dismissImportExportChoicePopUp");
        if ([mgr respondsToSelector:dis]) ((void (*)(id, SEL))objc_msgSend)(mgr, dis);
        TryEntry(mgr, @[@"importQR", @"startQRImport"], 0, img, code, done);
    };
    id m = gMgr;
    if (m && Obj(m, @"delegate") == wiz) { go(); return; }
    ((void (*)(id, SEL))objc_msgSend)(wiz, NSSelectorFromString(@"importExportChoice"));
    WaitFor(^BOOL{ return gMgr != nil && Obj(gMgr, @"delegate") == wiz; }, 3.0, ^(BOOL ok) {
        if (!ok) { done(NO, @"không lấy được QRCodeManager"); return; }
        go();
    });
}

static void ImportOne(id wiz, NSData *img, NSString *code, void (^done)(BOOL ok, NSString *why)) {
    NSData *cached = CacheGet(code);
    SEL impSel = NSSelectorFromString(@"importedData:code:");
    if (cached && o_imp && [wiz respondsToSelector:impSel]) {
        gBulkWiz = wiz; gBulkDone = NO; gPickedQR = nil; gLastImg = img; gLastImgCode = code;
        Log([NSString stringWithFormat:@"[bulk] dùng preset đã lưu (bỏ qua bộ chọn QR + tải mạng): %@", code]);
        gReplay = YES;
        @try { ((void (*)(id, SEL, id, id))objc_msgSend)(wiz, impSel, cached, code); }
        @catch (NSException *e) { Log([NSString stringWithFormat:@"[bulk] preset lỗi: %@", e]); }
        gReplay = NO;
        WaitFor(^BOOL{ return gBulkDone; }, 6.0, ^(BOOL ok) {
            if (ok) { After(0.02, ^{ done(YES, nil); }); return; }
            Log(@"[bulk] preset đã lưu không dùng được, quay về cách thường");
            CacheDrop(code); gBulkDone = NO;
            ImportOneSlow(wiz, img, code, done);
        });
        return;
    }
    ImportOneSlow(wiz, img, code, done);
}

static NSMutableArray *gDetectLines;
static BOOL NDIsTextLayer(id L) {
    @try {
        if (Bool(L, @"is3DLayer") || Bool(L, @"isNullLayer")) return NO;
        id n = Obj(L, @"animatedTextEffectNameForThisLayer");
        if ([n isKindOfClass:[NSString class]] && [(NSString *)n length] && ![(NSString *)n isEqualToString:@"None"]) return YES;
    } @catch (NSException *e) {}
    return NO;
}
static NSString *NDDetect(id wiz) {
    @try {
        id eng = FindEngine(wiz); if (!eng) return @"";
        Ivar iv = class_getInstanceVariable([eng class], "layers");
        NSArray *layers = iv ? [(NSArray *)object_getIvar(eng, iv) copy] : nil;
        NSMutableArray *tx = [NSMutableArray array], *d3 = [NSMutableArray array];
        for (id L in layers) {
            if (![L respondsToSelector:NSSelectorFromString(@"layerNum")]) continue;
            long long ln = Num(L, @"layerNum") + 1;
            if (Bool(L, @"is3DLayer")) [d3 addObject:@(ln)]; else if (NDIsTextLayer(L)) [tx addObject:@(ln)];
            Log([NSString stringWithFormat:@"[detect] layer=%lld type=%d 3d=%d text=%d", ln, (int)Num(L, @"layerType"), (int)Bool(L, @"is3DLayer"), (int)NDIsTextLayer(L)]);
        }
        NSMutableArray *parts = [NSMutableArray array];
        if (tx.count) [parts addObject:[@"Văn bản: lớp " stringByAppendingString:[[tx valueForKey:@"stringValue"] componentsJoinedByString:@", "]]];
        if (d3.count) [parts addObject:[@"3D: lớp " stringByAppendingString:[[d3 valueForKey:@"stringValue"] componentsJoinedByString:@", "]]];
        return [parts componentsJoinedByString:@" · "];
    } @catch (NSException *e) { return @""; }
}
static void NDDetectNote(id wiz, long long scene) {
    NSString *d = NDDetect(wiz); if (!d.length) return;
    if (!gDetectLines) gDetectLines = [NSMutableArray array];
    [gDetectLines addObject:[NSString stringWithFormat:@"Scene %lld · %@", scene, d]];
}
static void SinglePicked(NSArray *imgs) {
    NSData *img = imgs.firstObject; UIViewController *wiz = FindWiz();
    if (!img || !wiz) return;
    NSString *code = ReadCode(img);
    if (!code) { QuickToast(@"Không đọc được code trong ảnh này"); return; }
    Log([NSString stringWithFormat:@"[code] nhập ảnh QR vào Scene hiện tại: %@", code]);
    gBulk = YES; gBulkCancel = NO; AlertWatch(YES);
    ImportOne(wiz, img, code, ^(BOOL ok, NSString *why) {
        gBulk = NO; AlertWatch(NO); gBulkWiz = nil;
        if (ok) { QuickToast(@"Đã nhập code vào Scene"); After(0.35, ^{ NSString *d = NDDetect(wiz); if (d.length) QuickToast(d); }); }
        else { Log([NSString stringWithFormat:@"[code] lỗi: %@", why]); QuickToast([@"Nhập chưa được: " stringByAppendingString:why ?: @""]); }
    });
}

@interface NDBulk : NSObject
@property (nonatomic, strong) NSArray *imgs, *codes;
@property (nonatomic, strong) id rev; @property (nonatomic, strong) NSArray *scenes;
@property (nonatomic, assign) long long st, n; @property (nonatomic, assign) BOOL same;
@property (nonatomic, assign) CFAbsoluteTime t0;
@property (nonatomic, strong) NSMutableArray *okList, *failList, *mediaOK, *outList, *outCodes;
@property (nonatomic, strong) NSArray *media;
@property (nonatomic, assign) BOOL appPick, capturing;
@end
@implementation NDBulk
@end

static NSTimer *gAlertTimer;
// Tự bấm bỏ qua các hộp thông báo (UIAlertController) của app trong lúc chạy hàng loạt
static void AutoAlert(void) {
    if (gCapturing) return;
    UIViewController *t = TopVC();
    if (![t isKindOfClass:[UIAlertController class]]) return;
    UIAlertController *ac = (UIAlertController *)t;
    if ([ac.title isEqualToString:@"Nhật ký VideoStarTool"] || [ac.title isEqualToString:@"VideoStarTool"] || [ac.title isEqualToString:@"Thư viện"] || [ac.title isEqualToString:@"Thư viện nền"]) return;
    NSArray *prefer = @[@"bỏ qua", @"để sau", @"không", @"đóng", @"ok", @"đồng ý", @"tiếp tục", @"skip", @"later", @"dismiss", @"close", @"continue", @"no"];
    UIAlertAction *pick = nil;
    for (NSString *k in prefer) {
        for (UIAlertAction *a in ac.actions) {
            NSString *tt = [(a.title ?: @"") precomposedStringWithCanonicalMapping].lowercaseString;
            if (a.style != UIAlertActionStyleDestructive && a.enabled && [tt hasPrefix:k]) { pick = a; break; }
        }
        if (pick) break;
    }
    if (!pick) for (UIAlertAction *a in ac.actions) if (a.style == UIAlertActionStyleCancel) { pick = a; break; }
    if (!pick) for (UIAlertAction *a in ac.actions) if (a.style != UIAlertActionStyleDestructive) { pick = a; break; }
    Log([NSString stringWithFormat:@"[bulk] tự bỏ qua thông báo \"%@\" | %@ -> %@", ac.title, ac.message, pick.title]);
    if (!pick) return;
    void (^h)(UIAlertAction *) = nil; @try { h = [pick valueForKey:@"handler"]; } @catch (NSException *e) {}
    [ac dismissViewControllerAnimated:NO completion:^{ if (h) h(pick); }];
}
static BOOL InOurUI(UIView *v) {
    for (UIView *x = v; x; x = x.superview) { if (x.tag == 0x4E50 || x == gIntro || x == gCover || x == gProg || x == [NDUI shared].overlay || x == [NDUI shared].fab) return YES; }
    return NO;
}
static void LogNotices(UIView *v, int d, NSMutableSet *seen) {
    if (!v || d > 16 || v.hidden || v.alpha < 0.1 || InOurUI(v)) return;
    if ([v isKindOfClass:[UILabel class]]) {
        NSString *t = ((UILabel *)v).text;
        if (t.length >= 12 && ![seen containsObject:t] && seen.count < 60) { [seen addObject:t]; Log([NSString stringWithFormat:@"[notice] \"%@\" (trong %@)", t, NSStringFromClass([v.superview class])]); }
    }
    for (UIView *sv in v.subviews) LogNotices(sv, d + 1, seen);
}
static void AutoPopup(void) {
    if (gCapturing) return;
    static CFAbsoluteTime last = 0; static NSMutableSet *seen;
    if (!seen) seen = [NSMutableSet set];
    UIWindow *w = KeyWindow(); if (!w) return;
    LogNotices(w, 0, seen);
    if (CFAbsoluteTimeGetCurrent() - last < 0.5) return;
    // cửa sổ xem trước (MLLPreview) hiện ra giữa chừng: tự bấm Hoàn thành / Xong
    UIViewController *top = TopVC();
    if (top && [NSStringFromClass([top class]) containsString:@"Preview"]) {
        for (NSString *k in @[@"hoàn thành", @"xong", @"done", @"finish"]) {
            UIButton *pb = FindBtn(top.view, k, YES, 0);
            if (pb && !InOurUI(pb)) { last = CFAbsoluteTimeGetCurrent(); Log(@"[bulk] cửa sổ xem trước: tự bấm Hoàn thành"); [pb sendActionsForControlEvents:UIControlEventTouchUpInside]; return; }
        }
    }
    for (NSString *k in @[@"đã hiểu", @"hiểu rồi", @"tiếp tục", @"continue", @"đồng ý", @"bỏ qua", @"không, cảm ơn", @"không cảm ơn", @"để sau", @"đóng", @"ok", @"got it", @"no thanks", @"maybe later", @"later", @"dismiss", @"close"]) {
        UIButton *b = FindBtn(w, k, YES, 0);
        if (b && !InOurUI(b)) { last = CFAbsoluteTimeGetCurrent(); Log([NSString stringWithFormat:@"[bulk] tự bấm \"%@\" trên popup", k]); [b sendActionsForControlEvents:UIControlEventTouchUpInside]; return; }
    }
}
static void AlertWatch(BOOL on) {
    [gAlertTimer invalidate]; gAlertTimer = nil;
    if (on) gAlertTimer = [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *tm) { if (!gBulk) { [tm invalidate]; return; } if (gPause3D) return; AutoAlert(); AutoPopup(); }];
}
static BOOL gAppPick; static NSInteger gArmSession;
static void BulkFinish(NDBulk *c, NSString *abortWhy);
#define BulkFinishFwd BulkFinish
static void OpenAppPicker(id wiz) {
    SEL pn = NSSelectorFromString(@"pickNewContent"), sp = NSSelectorFromString(@"showPhotoPicker");
    // mở thẳng bộ chọn Ảnh (Photos) của app, bỏ qua menu chọn loại layer
    gVidAsset = nil;
    if (o_vid && [wiz respondsToSelector:pn]) { Log(@"[replace] mở bảng thay nội dung của app (ảnh hoặc video)"); ((void (*)(id, SEL))objc_msgSend)(wiz, pn); }
    else if ([wiz respondsToSelector:sp]) { Log(@"[replace] mở showPhotoPicker (chọn ảnh từ Photos)"); ((void (*)(id, SEL))objc_msgSend)(wiz, sp); }
    else if ([wiz respondsToSelector:pn]) { Log(@"[replace] không có showPhotoPicker, mở pickNewContent"); ((void (*)(id, SEL))objc_msgSend)(wiz, pn); }
}
static void ApplyPins(id eng, NSArray *pins, void (^fin)(void)) {
    SEL setSel = NSSelectorFromString(@"setupImage:layerNum:layerType:clearMask:");
    Ivar iv = class_getInstanceVariable([eng class], "layers");
    NSArray *layers = iv ? [(NSArray *)object_getIvar(eng, iv) copy] : nil;
    if (!o_setup) { Log(@"[pin] chưa hook setupImage"); fin(); return; }
    NDPace(pins.count, StepGap(), ^(NSUInteger k) {
        NSDictionary *p = pins[k]; unsigned long long ln = (unsigned long long)MAX(1, [p[@"layer"] intValue]) - 1; int ty = 1; BOOL found = NO;
        for (id L in layers) if (Classify(L) >= 0 && (unsigned long long)Num(L, @"layerNum") == ln) { ty = (int)Num(L, @"layerType"); found = YES; break; }
        if (!found) { Log([NSString stringWithFormat:@"[pin] không có layer %llu", ln + 1]); return; }
        @try { NSArray *ims = p[@"imgs"]; NSUInteger pick = 0;
            if (ims.count > 1) {   // nhiều ảnh: chọn ngẫu nhiên, không trùng ảnh lần trước của layer này
                if (!gPinLast) gPinLast = [NSMutableDictionary dictionary];
                NSNumber *last = gPinLast[p[@"key"]]; pick = arc4random_uniform((uint32_t)ims.count);
                if (last && pick == last.unsignedIntegerValue) pick = (pick + 1) % ims.count;
                gPinLast[p[@"key"]] = @(pick);
            }
            ((SetupFn)o_setup)(eng, setSel, ims[pick], ln, ty, NO); Log([NSString stringWithFormat:@"[pin] layer %llu (%@) type=%d đã thay ảnh riêng", ln + 1, p[@"kind"], ty]); }
        @catch (NSException *e) { Log([NSString stringWithFormat:@"[pin] layer %llu lỗi: %@", ln + 1, e]); }
    }, ^{ NDRefreshPreview(); fin(); });
}
static void PostImport(NDBulk *c, long long i, long long scene, id wiz, void (^done)(void)) {
    if (gBulkCancel) { done(); return; }
    NSArray *pins = (gPinMap && i >= 0 && i < (long long)c.codes.count) ? gPinMap[c.codes[i]] : nil;
    if (pins.count) {
        NSMutableSet *sk = [NSMutableSet set]; for (NSDictionary *p in pins) [sk addObject:p[@"layer"]];
        gPinSkip = sk;
        void (^orig)(void) = done;
        done = ^{
            id eng = FindEngine(wiz);
            if (eng && !gBulkCancel) After(0.05, ^{ ApplyPins(eng, pins, ^{ gPinSkip = nil; orig(); }); });
            else { gPinSkip = nil; orig(); }
        };
    }
    if (c.appPick && !c.media.count && !c.capturing && gSetupHooked) {
        // Scene đầu: hiện bảng chọn ảnh của app, người dùng chọn 1 lần, tool dùng ảnh đó cho mọi Scene
        c.capturing = YES; gCapturing = YES; NSInteger sess = ++gArmSession;
        CoverShow(NO); SetProg(nil); [UIView setAnimationsEnabled:YES];
        QuickToast(@"Chọn ảnh ở bảng của app, tool dùng cho mọi Scene");
        gArm = YES; gFilling = NO;
        gCapCB = ^(UIImage *img) {
            gCapturing = NO; c.media = @[img ?: [UIImage new]]; [c.mediaOK addObject:@(scene + 1)];
            Log([NSString stringWithFormat:@"[bulk] đã chọn ảnh từ bảng app (scene %lld)", scene + 1]);
            CoverShow(YES); CoverFrac((CGFloat)i / (CGFloat)MAX(c.n, (long long)1)); if (kFastNoAnim) [UIView setAnimationsEnabled:NO];
            After(0.06, ^{ done(); });
        };
        OpenAppPicker(wiz);
        __block CFAbsoluteTime goneAt = 0;
        WaitFor(^BOOL{
            if (!gCapCB || gBulkCancel || sess != gArmSession) return YES;
            if (FindWiz()) { goneAt = 0; return NO; }
            if (!goneAt) goneAt = CFAbsoluteTimeGetCurrent();
            return CFAbsoluteTimeGetCurrent() - goneAt > 2.5; // người dùng bấm Hủy, đóng Multi-Layer
        }, 900.0, ^(BOOL ok) {
            if (gCapCB) { // chưa chọn ảnh mà đóng bảng / hết giờ: dừng hẳn, không chạy tiếp
                gCapCB = nil; gArm = NO; gCapturing = NO; gBulkCancel = YES;
                Log(@"[bulk] chưa chọn ảnh nên dừng");
                BulkFinishFwd(c, @"Chưa chọn ảnh nên đã dừng. Bắt buộc chọn ảnh xong mới chạy.");
            }
        });
        return;
    }
    if (c.media.count && gVidAsset && o_vid) {
        id eng = FindEngine(wiz);
        if (eng) {
            SetProg([NSString stringWithFormat:@"Phân cảnh %lld: đang thay video vào các layer…", scene + 1]);
            // chờ engine nạp xong các layer của preset rồi mới thay, thay quá sớm làm hình bị lỗi
            After(0.07, ^{
                FillVideoAsync(eng, gVidAsset, ULLONG_MAX, gVidVol, gVidMulti, StepGap(), ^(NSDictionary *r) {
                    Log([NSString stringWithFormat:@"[bulk] thay video scene %lld: %@", scene + 1, r]);
                    if ([r[@"done"] count]) [c.mediaOK addObject:@(scene + 1)]; else [c.failList addObject:[NSString stringWithFormat:@"Scene %lld: không có layer để thay video", scene + 1]];
                    After(0.05, ^{ done(); });
                });
            });
        } else { [c.failList addObject:[NSString stringWithFormat:@"Scene %lld: không tìm thấy engine", scene + 1]]; done(); }
        return;
    }
    if (c.media.count) {
        UIImage *im = c.media[(NSUInteger)i % c.media.count];
        id eng = FindEngine(wiz);
        if (im && eng) {
            SetProg([NSString stringWithFormat:@"Phân cảnh %lld: đang thay ảnh vào các layer…", scene + 1]);
            FillLayersAsync(eng, im, ULLONG_MAX, 0, NO, StepGap(), ^(NSDictionary *r) {
                Log([NSString stringWithFormat:@"[bulk] thay ảnh scene %lld: %@", scene + 1, r]);
                if ([r[@"done"] count]) [c.mediaOK addObject:@(scene + 1)];
                else [c.failList addObject:[NSString stringWithFormat:@"Scene %lld: không có layer ảnh để thay", scene + 1]];
                done();
            });
            return;
        } else [c.failList addObject:[NSString stringWithFormat:@"Scene %lld: không thay được ảnh (%@)", scene + 1, im ? @"không tìm thấy engine" : @"ảnh lỗi"]];
    }
    done();
}
static void BulkFinish(NDBulk *c, NSString *abortWhy) {
    if (gHaptic) { UINotificationFeedbackGenerator *hg = [UINotificationFeedbackGenerator new]; [hg notificationOccurred:UINotificationFeedbackTypeSuccess]; }
    gCapturing = NO; gCapCB = nil; gBulk = NO; gPinMap = nil; gPinSkip = nil; AlertWatch(NO); gBulkWiz = nil; gBulkDone = NO; gExporting = NO; SetProg(nil); CoverFrac(1);
    { UIViewController *lw = FindWiz(); SEL cs = NSSelectorFromString(@"cancel"); if (lw && abortWhy && [lw respondsToSelector:cs]) ((void (*)(id, SEL))objc_msgSend)(lw, cs); }
    NSMutableArray *lines = [NSMutableArray array];
    if (gDetectLines.count) { for (NSString *dl in gDetectLines) [lines addObject:dl]; [gDetectLines removeAllObjects]; }
    if (c.okList.count) [lines addObject:[@"Đã nhập + bấm Tạo: Scene " stringByAppendingString:[[c.okList valueForKey:@"stringValue"] componentsJoinedByString:@" · "]]];
    if (c.mediaOK.count) [lines addObject:[@"Đã thay ảnh: Scene " stringByAppendingString:[[c.mediaOK valueForKey:@"stringValue"] componentsJoinedByString:@" · "]]];
    for (NSString *f in c.failList) [lines addObject:f];
    if (abortWhy) [lines addObject:abortWhy];
    [lines addObject:[NSString stringWithFormat:@"Hoàn tất trong %.1f giây", CFAbsoluteTimeGetCurrent() - c.t0]];
    BOOL any = c.okList.count > 0;
    After(0.25, ^{ CoverShow(NO); });
    [UIView setAnimationsEnabled:YES];
    [[NDUI shared] popupIcon:any ? @"checkmark" : @"exclamationmark"
                       title:any ? @"Đã xong" : @"Chưa nhập được QR"
                         big:any ? [NSString stringWithFormat:@"%lu", (unsigned long)c.okList.count] : nil
                     caption:any ? @"Scene đã tạo" : nil lines:lines];
}
static int gMemWait;
@interface NDPBtn : UIButton @property (nonatomic, copy) void (^act)(void); @end
@implementation NDPBtn
- (void)fire { if (self.act) self.act(); }
@end
static NSArray *ND3DLayers(id wiz) {
    NSMutableArray *r = [NSMutableArray array];
    @try {
        id eng = FindEngine(wiz); if (!eng) return r;
        Ivar iv = class_getInstanceVariable([eng class], "layers");
        for (id L in (iv ? [(NSArray *)object_getIvar(eng, iv) copy] : @[])) {
            if (![L respondsToSelector:NSSelectorFromString(@"layerNum")]) continue;
            if (Bool(L, @"is3DLayer")) [r addObject:@((unsigned long long)Num(L, @"layerNum"))];
        }
    } @catch (NSException *e) {}
    return r;
}
// Gặp lớp 3D: dừng, chọn/nháy layer 3D, hiện thanh nhỏ ở trên cùng, chờ bạn nhập 3D xong bấm Tiếp tục
static void NDPause3D(NSArray *l3, long long scene, id wiz, void (^resume)(void)) {
    UIWindow *w = KeyWindow(); if (!w) { resume(); return; }
    gPause3D = YES;
    SetProg(nil);
    SEL sl = NSSelectorFromString(@"selectLayerNum:flash:");
    @try { if ([wiz respondsToSelector:sl]) ((void (*)(id, SEL, unsigned long long, BOOL))objc_msgSend)(wiz, sl, [l3.firstObject unsignedLongLongValue], YES); } @catch (NSException *e) {}
    NSMutableArray *nums = [NSMutableArray array]; for (NSNumber *n in l3) [nums addObject:@(n.unsignedLongLongValue + 1)];
    NSString *ls = [nums componentsJoinedByString:@", "];
    Log([NSString stringWithFormat:@"[3d] Scene %lld có lớp 3D: layer %@ -> tạm dừng chờ người dùng", scene + 1, ls]);
    CGFloat bw = MIN(w.bounds.size.width - 28, 420), bh = 128;
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake((w.bounds.size.width - bw) / 2, w.safeAreaInsets.top + 8, bw, bh)];
    bar.backgroundColor = [UIColor colorWithWhite:0.03 alpha:0.97]; bar.layer.cornerRadius = 30; bar.layer.borderWidth = 1.5; bar.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.85].CGColor;
    bar.layer.shadowColor = UIColor.whiteColor.CGColor; bar.layer.shadowOpacity = 0.15; bar.layer.shadowRadius = 18; bar.layer.shadowOffset = CGSizeZero;
    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(18, 12, bw - 36, 24)]; t.text = [NSString stringWithFormat:@"Scene %lld có lớp 3D (layer %@)", scene + 1, ls];
    t.font = [UIFont fontWithName:@"MarkerFelt-Wide" size:18] ?: [UIFont systemFontOfSize:18 weight:UIFontWeightHeavy]; t.textColor = UIColor.whiteColor; t.textAlignment = NSTextAlignmentCenter; t.adjustsFontSizeToFitWidth = YES; t.minimumScaleFactor = 0.7; [bar addSubview:t];
    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(18, 38, bw - 36, 18)]; sub.text = @"Nhập 3D cho layer đang nháy, xong bấm Tiếp tục";
    sub.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium]; sub.textColor = [UIColor colorWithWhite:1 alpha:0.6]; sub.textAlignment = NSTextAlignmentCenter; [bar addSubview:sub];
    __block BOOL fin = NO;
    void (^end)(BOOL) = ^(BOOL cont) {
        if (fin) return; fin = YES; gPause3D = NO; [bar removeFromSuperview];
        if (!cont) gBulkCancel = YES;
        After(0.2, resume);
    };
    CGFloat bwid = (bw - 36 - 10) / 2;
    NDPBtn *go = [NDPBtn buttonWithType:UIButtonTypeCustom]; go.frame = CGRectMake(18, 68, bwid * 1.35, 44); go.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1]; go.layer.cornerRadius = 22;
    [go setTitle:@"Tiếp tục" forState:UIControlStateNormal]; [go setTitleColor:UIColor.blackColor forState:UIControlStateNormal]; go.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    go.act = ^{ end(YES); }; [go addTarget:go action:@selector(fire) forControlEvents:UIControlEventTouchUpInside]; [bar addSubview:go];
    NDPBtn *st = [NDPBtn buttonWithType:UIButtonTypeCustom]; st.frame = CGRectMake(18 + bwid * 1.35 + 10, 68, bw - 36 - bwid * 1.35 - 10, 44); st.backgroundColor = [UIColor colorWithWhite:0.1 alpha:1]; st.layer.cornerRadius = 22; st.layer.borderWidth = 1.2; st.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.5].CGColor;
    [st setTitle:@"Dừng" forState:UIControlStateNormal]; [st setTitleColor:UIColor.whiteColor forState:UIControlStateNormal]; st.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    st.act = ^{ end(NO); }; [st addTarget:st action:@selector(fire) forControlEvents:UIControlEventTouchUpInside]; [bar addSubview:st];
    bar.alpha = 0; bar.transform = CGAffineTransformMakeTranslation(0, -20); [w addSubview:bar];
    [UIView animateWithDuration:0.3 animations:^{ bar.alpha = 1; bar.transform = CGAffineTransformIdentity; }];
}
static int gOrderFix;
static void BulkStep(NDBulk *c, long long i) {
    if (i >= c.n) { BulkFinish(c, nil); return; }
    if (gBulkCancel) { BulkFinish(c, @"Đã dừng theo yêu cầu."); return; }
    // giữ bộ nhớ: nếu iOS sắp hết RAM cho app thì nghỉ vài giây cho app giải phóng, tránh bị hệ thống tắt app
    { size_t avail = os_proc_available_memory(); double mb = avail / 1048576.0;
      Log([NSString stringWithFormat:@"[mem] scene %lld/%lld: còn %.0f MB trước khi iOS tắt app", i + 1, c.n, mb]);
      if (avail > 0 && mb < 450 && gMemWait < 8) {
          gMemWait++; SetProg([NSString stringWithFormat:@"Bộ nhớ gần đầy (còn %.0f MB)\nnghỉ vài giây để app giải phóng…", mb]);
          [[NSNotificationCenter defaultCenter] postNotificationName:UIApplicationDidReceiveMemoryWarningNotification object:UIApplication.sharedApplication];
          After(3.0, ^{ BulkStep(c, i); }); return;
      }
      if (avail > 0 && mb < 200) { BulkFinish(c, [NSString stringWithFormat:@"Dừng ở Scene %lld vì bộ nhớ gần cạn (%.0f MB), tránh văng app. Mở lại app rồi chạy tiếp từ Scene này.", i + 1, mb]); return; }
      gMemWait = 0; }
    long long scene = c.same ? c.st : (c.scenes.count ? [c.scenes[(NSUInteger)i] longLongValue] : c.st + i);
    CoverFrac((CGFloat)i / (CGFloat)MAX(c.n, (long long)1));
    SetProg(c.same ? [NSString stringWithFormat:@"Nhiều code · 1 Scene\nCode %lld/%lld → phân cảnh %lld", i + 1, c.n, scene + 1] : [NSString stringWithFormat:@"Nhập QR hàng loạt (%lu ảnh)\nĐang nạp ảnh %lld/%lld → phân cảnh %lld", (unsigned long)c.imgs.count, i + 1, c.n, scene + 1]);
    GoToScene(c.rev, scene, 0, ^(BOOL a) {
        if (!a) { BulkFinish(c, [NSString stringWithFormat:@"Không chuyển được tới Scene %lld.", scene + 1]); return; }
        OpenWiz(c.rev, ^(id wiz) {
            if (!wiz) { BulkFinish(c, [NSString stringWithFormat:@"Không mở được Multi-Layer của Scene %lld.", scene + 1]); return; }
            // chống nhập sai Scene: Multi-Layer phải đang mở đúng Scene cần nhập, nếu lệch thì đóng và chuyển lại
            if (Num(c.rev, @"sceneIndex") != scene && gOrderFix < 4 && !gBulkCancel) {
                gOrderFix++; Log([NSString stringWithFormat:@"[scene] lệch Scene (đang %lld, cần %lld) -> chuyển lại lần %d", Num(c.rev, @"sceneIndex") + 1, scene + 1, gOrderFix]);
                CloseWiz(wiz, NO, ^(BOOL closed) { After(0.1, ^{ BulkStep(c, i); }); });
                return;
            }
            gOrderFix = 0;
            ImportOne(wiz, c.imgs[i], c.codes[i], ^(BOOL ok, NSString *why) {
                void (^finishScene)(void) = ^{
                    if (ok) SetProg([NSString stringWithFormat:@"Phân cảnh %lld: đang tạo · tự lưu khi xong (%lld/%lld)", scene + 1, i + 1, c.n]);
                    CloseWiz(wiz, ok, ^(BOOL closed) {
                        if (!closed) { BulkFinish(c, [NSString stringWithFormat:@"Không đóng được Multi-Layer ở Scene %lld.", scene + 1]); return; }
                        BulkStep(c, i + 1);
                    });
                };
                if (ok) { [c.okList addObject:@(scene + 1)]; NDDetectNote(wiz, scene + 1); PostImport(c, i, scene, wiz, ^{ NSArray *l3 = ND3DLayers(wiz); if (l3.count && !gBulkCancel && ![[NSUserDefaults standardUserDefaults] boolForKey:@"nd.skip3d"]) NDPause3D(l3, scene, wiz, finishScene); else finishScene(); }); }
                else {
                    [c.failList addObject:[NSString stringWithFormat:@"Scene %lld: %@", scene + 1, why]];
                    Log([NSString stringWithFormat:@"[bulk] scene %lld lỗi: %@", scene + 1, why]);
                    finishScene();
                }
            });
        });
    });
}
static void BulkRun(NSArray *imgs, NSArray *codes, NSArray *media) {
    NDUI *ui = [NDUI shared];
    if (gBulk) { [ui popupIcon:@"exclamationmark" title:@"Đang nhập QR" big:nil caption:nil lines:@[@"Đợi lượt hiện tại xong hoặc bấm Dừng."]]; return; }
    UIViewController *rev = FindVC(NSClassFromString(@"VideoReviewEditVC"), KeyWindow().rootViewController, 0);
    if (!rev || FindWiz()) { [ui popupIcon:@"exclamationmark" title:@"Chưa mở màn Hợp nhất" big:nil caption:nil lines:@[@"Hãy mở màn chỉnh Scene của Video Star rồi thử lại."]]; return; }
    if (!imgs.count) { [ui popupIcon:@"exclamationmark" title:@"Không đọc được ảnh QR" big:nil caption:nil lines:@[@"Hãy chọn lại ảnh QR."]]; return; }
    unsigned long long st = IvarU64(rev, "startScene"), ls = IvarU64(rev, "lastScene");
    long long cur = Num(rev, @"sceneIndex");
    if (st == ULLONG_MAX || ls == ULLONG_MAX || ls < st || ls - st > 400) { st = (unsigned long long)cur; ls = st + imgs.count - 1; Log(@"[bulk] không đọc được khoảng Hợp nhất, dùng Scene hiện tại làm đầu"); }
    long long n = MIN((long long)imgs.count, (long long)(ls - st + 1));
    BOOL chain = gChain; gChain = NO;
    if (chain) { st = (unsigned long long)MAX(cur, (long long)0); n = (long long)imgs.count; Log([NSString stringWithFormat:@"[chain] %lld code lần lượt vào Scene %llu", n, st + 1]); }
    NSArray *sl = (!chain && gSceneList.count) ? gSceneList : nil; gSceneList = nil;
    if (sl) { n = MIN((long long)imgs.count, (long long)sl.count); st = (unsigned long long)[sl[0] longLongValue]; Log([NSString stringWithFormat:@"[bulk] Scene tự chọn: %@", [sl componentsJoinedByString:@","]]); }
    Log([NSString stringWithFormat:@"[bulk] range=%llu..%llu ảnh=%lu => %lld scene", st, ls, (unsigned long)imgs.count, n]);
    Ivar mp = class_getInstanceVariable([rev class], "mergePanel");
    id panel = mp ? object_getIvar(rev, mp) : nil;
    if (panel && [rev respondsToSelector:NSSelectorFromString(@"closeMergePanel")]) ((void (*)(id, SEL))objc_msgSend)(rev, NSSelectorFromString(@"closeMergePanel"));
    gBulk = YES; gBulkCancel = NO; AlertWatch(YES);
    CoverShow(YES); CoverFrac(0); if (kFastNoAnim) [UIView setAnimationsEnabled:NO];
    NDBulk *c = [NDBulk new];
    c.appPick = gAppPick && !media.count; gAppPick = NO;
    c.same = chain; c.imgs = imgs; c.codes = codes; c.rev = rev; c.st = (long long)st; c.scenes = sl; c.n = n; c.t0 = CFAbsoluteTimeGetCurrent();
    c.okList = [NSMutableArray array]; c.failList = [NSMutableArray array]; c.mediaOK = [NSMutableArray array]; c.outList = [NSMutableArray array]; c.outCodes = [NSMutableArray array];
    { NSMutableArray *um = [NSMutableArray array]; for (NSData *d in media) { UIImage *u = NormImage(d, 2160); if (u) [um addObject:u]; } c.media = um; }
    BulkStep(c, 0);
}
static void MediaPicked(NSArray *media) { gAppPick = NO; BulkRun(gPendImgs, gPendCodes, media); }
static void MediaAsk(NSArray *imgs, NSArray *codes) {
    gPendImgs = imgs; gPendCodes = codes; gAppPick = NO; gVidAsset = nil;
    ChoicePopup(@"Nội dung thay", @"Chọn nội dung thay vào các Scene:", @[@"Chọn trong bảng của Video Star", @"Chọn ảnh từ Photos", @"Không thay"], ^(NSInteger k) {
        if (k == 0) { gAppPick = YES; BulkRun(gPendImgs, gPendCodes, @[]); }
        else if (k == 1) After(0.3, ^{ PresentPicker(30, 2, YES); });
        else BulkRun(gPendImgs, gPendCodes, @[]);
    });
}
static void BulkPrepare(NSArray *imgs) {
    NDUI *ui = [NDUI shared];
    NSMutableArray *keepImgs = [NSMutableArray array], *keepCodes = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSUInteger used = 0, dup = 0, bad = 0;
    for (NSData *d in imgs) {
        NSString *code = ReadCode(d);
        if (!code) { bad++; continue; }
        if ([seen containsObject:code]) { dup++; continue; }
        [seen addObject:code]; [keepImgs addObject:d]; [keepCodes addObject:code];
    }
    { NSUserDefaults *u = [NSUserDefaults standardUserDefaults]; NSInteger lo = [u integerForKey:@"nd.rangeFrom"], hi = [u integerForKey:@"nd.rangeTo"];
      if (lo > 0 || hi > 0) {
        NSInteger a = MAX(lo, 1), b = hi > 0 ? hi : (NSInteger)keepImgs.count; NSMutableArray *ki = [NSMutableArray array], *kc = [NSMutableArray array];
        for (NSInteger q = a; q <= b && q <= (NSInteger)keepImgs.count; q++) { [ki addObject:keepImgs[q - 1]]; [kc addObject:keepCodes[q - 1]]; }
        Log([NSString stringWithFormat:@"[bulk] giới hạn khoảng code %ld-%ld: giữ %lu/%lu", (long)a, (long)b, (unsigned long)ki.count, (unsigned long)keepImgs.count]);
        keepImgs = ki; keepCodes = kc;
      } }
    Log([NSString stringWithFormat:@"[bulk] đọc code: mới=%lu đã nhập=%lu trùng=%lu lỗi=%lu", (unsigned long)keepImgs.count, (unsigned long)used, (unsigned long)dup, (unsigned long)bad]);
    NSString *sum = [NSString stringWithFormat:@"Đọc %lu ảnh: %lu code mới · %lu đã nhập trước đó · %lu trùng trong lượt này · %lu không đọc được.", (unsigned long)imgs.count, (unsigned long)keepImgs.count, (unsigned long)used, (unsigned long)dup, (unsigned long)bad];
    if (!keepImgs.count) { [ui popupIcon:@"exclamationmark" title:@"Không có code mới" big:nil caption:nil lines:@[sum, @"Hãy chọn ảnh QR khác."]]; return; }
    if (used + dup + bad == 0) { MediaAsk(keepImgs, keepCodes); return; }
    ConfirmPopup(@"Phát hiện code đã nhập hoặc trùng", [sum stringByAppendingString:@" Tool sẽ chỉ nhập các code mới."], @"Tiếp tục", ^{ MediaAsk(keepImgs, keepCodes); });
}
static void ChainPicked(NSArray *imgs) {
    // đọc code theo đúng thứ tự đã chọn (1, 1.1, 1.2 …), không lọc trùng/lịch sử
    NSMutableArray *ims = [NSMutableArray array], *cds = [NSMutableArray array]; NSUInteger bad = 0;
    for (NSData *d in imgs) { NSString *code = ReadCode(d); if (code) { [ims addObject:d]; [cds addObject:code]; } else bad++; }
    Log([NSString stringWithFormat:@"[chain] đọc được %lu code, lỗi %lu: %@", (unsigned long)cds.count, (unsigned long)bad, [cds componentsJoinedByString:@" → "]]);
    if (!cds.count) { [[NDUI shared] popupIcon:@"exclamationmark" title:@"Không đọc được QR" big:nil caption:nil lines:@[@"Hãy chọn lại các ảnh QR."]]; return; }
    NSString *sum = [NSString stringWithFormat:@"%lu code theo thứ tự: %@%@", (unsigned long)cds.count, [cds componentsJoinedByString:@" → "], bad ? [NSString stringWithFormat:@" (bỏ %lu ảnh lỗi)", (unsigned long)bad] : @""];
    WaitFor(^BOOL{ return ![TopVC() isKindOfClass:NSClassFromString(@"PHPickerViewController")] && !TopVC().isBeingDismissed; }, 2.0, ^(BOOL ok) {
        After(0.3, ^{ ConfirmPopup(@"Nhập nhiều code vào 1 Scene", [sum stringByAppendingString:@"\nXong code trước, tool nhập tiếp code sau vào cùng Scene."], @"Bắt đầu", ^{ gChain = YES; BulkRun(ims, cds, nil); }); });
    });
}
static void RepeatBegin(void) {
    ConfirmPopup(@"1 code nhiều lần",
                 @"Vào màn Hợp nhất của Video Star, bấm Cài đặt Đầu và Cài đặt Cuối để chọn khoảng Scene. Chọn 1 ảnh QR, nhập số lần, tool điền cùng 1 code vào từng Scene.",
                 @"Chọn ảnh QR", ^{ PresentPicker(1, 4, NO); });
}
static void RepeatNow(NSArray *imgs);
static void RepeatPicked(NSArray *imgs) {
    Log(@"[repeat] đã chọn ảnh, chờ bộ chọn đóng");
    // bộ chọn ảnh còn đang đóng -> present alert ngay sẽ bị bỏ; chờ nó đóng hẳn
    WaitFor(^BOOL{ return ![TopVC() isKindOfClass:NSClassFromString(@"PHPickerViewController")] && !TopVC().isBeingDismissed; }, 2.0, ^(BOOL ok) { After(0.3, ^{ RepeatNow(imgs); }); });
}
static void RepeatNow(NSArray *imgs) {
    NDUI *ui = [NDUI shared];
    NSData *d = imgs.firstObject; NSString *code = d ? ReadCode(d) : nil;
    if (!code) { [ui popupIcon:@"exclamationmark" title:@"Không đọc được QR" big:nil caption:nil lines:@[@"Ảnh này không có QR Video Star hợp lệ. Hãy chọn lại."]]; return; }
    UIViewController *rev = FindVC(NSClassFromString(@"VideoReviewEditVC"), KeyWindow().rootViewController, 0);
    if (!rev || FindWiz()) { [ui popupIcon:@"exclamationmark" title:@"Chưa mở màn Hợp nhất" big:nil caption:nil lines:@[@"Hãy mở màn chỉnh Scene của Video Star rồi thử lại."]]; return; }
    unsigned long long st = IvarU64(rev, "startScene"), ls = IvarU64(rev, "lastScene");
    Log([NSString stringWithFormat:@"[repeat] code=%@ range=%llu..%llu", code, st, ls]);
    BOOL known = !(st == ULLONG_MAX || ls == ULLONG_MAX || ls < st || ls - st > 400);
    long long maxN = known ? (long long)(ls - st + 1) : 60, def = known ? maxN : 5;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"1 code nhiều lần"
        message:[NSString stringWithFormat:@"Code: %@\n%@Nhập số lần (tối đa %lld):", code, known ? [NSString stringWithFormat:@"Khoảng Scene đã chọn: %lld Scene.\n", maxN] : @"Chưa đọc được khoảng Scene, sẽ bắt đầu từ Scene hiện tại.\n", maxN]
        preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.keyboardType = UIKeyboardTypeNumberPad; tf.text = [NSString stringWithFormat:@"%lld", def]; tf.placeholder = @"Số lần"; }];
    __weak UIAlertController *wac = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Tiếp tục" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        long long n = [wac.textFields.firstObject.text longLongValue];
        if (n < 1) n = def;
        if (n > maxN) n = maxN;
        NSMutableArray *ims = [NSMutableArray array], *cds = [NSMutableArray array];
        for (long long k = 0; k < n; k++) { [ims addObject:d]; [cds addObject:code]; }
        Log([NSString stringWithFormat:@"[bulk] 1 code nhiều lần: %@ x %lld", code, n]);
        After(0.2, ^{ MediaAsk(ims, cds); });
    }]];
    UIViewController *top = TopVC();
    Log([NSString stringWithFormat:@"[repeat] hiện hộp nhập số lần trên %@", NSStringFromClass([top class])]);
    NDShowAlert(ac);
}
#pragma mark - Thư viện code (bộ code đặt tên, lưu vĩnh viễn, không giới hạn)
static NSMutableArray *gLib; static int gLibKind; // 0 = Thư viện, 1 = Thư viện nền (riêng, dùng cho nút nhập 1 code)
static NSString *LibPath(void) {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [doc stringByAppendingPathComponent:gLibKind ? @"ngduong_lib2.json" : @"ngduong_lib.json"];
}
static void LibLoad(void) {
    if (gLib) return;
    gLib = [NSMutableArray array];
    NSData *d = [NSData dataWithContentsOfFile:LibPath()];
    id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    if ([j isKindOfClass:[NSArray class]]) for (id e in j) if ([e isKindOfClass:[NSDictionary class]]) [gLib addObject:[e mutableCopy]];
}
static void LibSave(void) {
    NSData *d = gLib ? [NSJSONSerialization dataWithJSONObject:gLib options:0 error:nil] : nil;
    if (d) [d writeToFile:LibPath() atomically:YES];
}
static void LibAsk(NSString *title, NSString *msg, NSString *def, NSString *okTitle, void (^ok)(NSString *)) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = def; tf.placeholder = @"Tên bộ code"; tf.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    __weak UIAlertController *wac = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:okTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *n = [wac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        ok(n.length ? n : def);
    }]];
    NDShowAlert(ac);
}



#pragma mark - Gói .vscb + ảnh layer riêng / 3D
static NSMutableDictionary *gPinDraft;
static id gDocDel;
static NSArray *LibPinsOf(NSDictionary *set, NSString *code) { NSArray *a = [set[@"pins"] objectForKey:code]; return [a isKindOfClass:[NSArray class]] ? a : @[]; }
static NSString *PinPath(NSString *file) { return [ImgDir() stringByAppendingPathComponent:file]; }
static NSArray *PinFilesOf(NSDictionary *p) { id f = p[@"files"]; if ([f isKindOfClass:[NSArray class]]) return f; NSString *o = p[@"file"]; return o ? @[o] : @[]; }
static void PinRemoveFiles(NSDictionary *p) { for (NSString *f in PinFilesOf(p)) [[NSFileManager defaultManager] removeItemAtPath:PinPath(f) error:nil]; }
static void LibUse(NSDictionary *set) {
    NSArray *codes = set[@"codes"]; if (!codes.count) return;
    NSMutableArray *imgs = [NSMutableArray array]; NSMutableDictionary *pm = [NSMutableDictionary dictionary]; NSUInteger np = 0;
    for (NSString *c in codes) {
        NSData *d = [NSData dataWithContentsOfFile:ImgPath(c)]; [imgs addObject:d ?: [NSData data]];
        NSMutableArray *arr = [NSMutableArray array];
        for (NSDictionary *p in LibPinsOf(set, c)) {
            NSMutableArray *ims = [NSMutableArray array];
            for (NSString *f in PinFilesOf(p)) { UIImage *u = [UIImage imageWithContentsOfFile:PinPath(f)]; if (u) [ims addObject:u]; }
            if (!ims.count) continue;
            [arr addObject:@{@"layer": p[@"layer"], @"imgs": ims, @"kind": p[@"kind"] ?: @"ovl", @"key": [NSString stringWithFormat:@"%@|%@", c, p[@"layer"]]}]; np++;
        }
        if (arr.count) pm[c] = arr;
    }
    gPinMap = pm.count ? pm : nil;
    Log([NSString stringWithFormat:@"[lib] dùng bộ '%@' (%lu code, %lu ảnh overlay)", set[@"name"], (unsigned long)codes.count, (unsigned long)np]);
    ScenePrompt([NSString stringWithFormat:@"Bộ \"%@\"", set[@"name"]],
                 [NSString stringWithFormat:@"%lu code%@.", (unsigned long)codes.count, np ? [NSString stringWithFormat:@", %lu ảnh overlay sẽ tự điền", (unsigned long)np] : @""],
                 @"Bắt đầu", ^{ MediaAsk(imgs, codes); });
}
// Tách phông xanh lá (green screen): pixel xanh -> trong suốt, viền mềm, bỏ ánh xanh còn lại
static UIImage *NDKeyGreen(UIImage *u) {
    CGImageRef cg = u.CGImage; if (!cg) return u;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg); if (!w || !h) return u;
    NSMutableData *buf = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf.mutableBytes, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs); if (!ctx) return u;
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
    uint8_t *p = (uint8_t *)buf.mutableBytes;
    for (size_t i = 0; i < w * h; i++, p += 4) {
        int a = p[3]; if (!a) continue;
        int r = p[0], g = p[1], b = p[2], m = r > b ? r : b, d = g - m;
        if (d <= 25 || g < 70) continue;
        float al = d >= 90 ? 0.f : (90 - d) / 65.f;
        p[0] = (uint8_t)(r * al); p[1] = (uint8_t)(m * al); p[2] = (uint8_t)(b * al); p[3] = (uint8_t)(a * al);
    }
    CGImageRef out = CGBitmapContextCreateImage(ctx); CGContextRelease(ctx);
    if (!out) return u;
    UIImage *res = [UIImage imageWithCGImage:out scale:1 orientation:UIImageOrientationUp]; CGImageRelease(out);
    return res ?: u;
}
static void LibPinGo(NSMutableDictionary *set, NSString *codeStr, NSString *layerStr, NSString *kind, BOOL pool) {
    NSArray *codes = set[@"codes"]; NSMutableArray *sel = [NSMutableArray array];
    NSString *cl = [codeStr lowercaseString];
    if (!cl.length || [cl containsString:@"all"] || [cl containsString:@"tất"] || [cl containsString:@"tat"] || [cl isEqualToString:@"*"]) { for (NSUInteger k = 0; k < codes.count; k++) [sel addObject:codes[k]]; }
    else for (NSString *q in [codeStr componentsSeparatedByCharactersInSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]]) {
        NSInteger ix = q.integerValue - 1; if (ix >= 0 && ix < (NSInteger)codes.count && ![sel containsObject:codes[ix]]) [sel addObject:codes[ix]];
    }
    if (!sel.count) { QuickToast([NSString stringWithFormat:@"Số code phải từ 1 đến %lu", (unsigned long)codes.count]); return; }
    NSMutableArray *layers = [NSMutableArray array];
    for (NSString *p in [layerStr componentsSeparatedByCharactersInSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]]) {
        NSInteger n = p.integerValue; if (n > 0 && ![layers containsObject:@(n)]) [layers addObject:@(n)];
    }
    if (!layers.count) { QuickToast(@"Chưa nhập số layer"); return; }
    gPinDraft = [@{@"set": set, @"codes": sel, @"layers": layers, @"kind": kind, @"pool": @(pool)} mutableCopy];
    NSUInteger nl = layers.count;
    After(0.25, ^{ PresentPicker(pool ? 12 : MAX((NSInteger)1, (NSInteger)nl), 8, YES); });
}
static void LibPinStart(NSMutableDictionary *set) {
    NSMutableArray *have = [NSMutableArray array]; { NSArray *cs = set[@"codes"]; for (NSUInteger q = 0; q < cs.count; q++) if (LibPinsOf(set, cs[q]).count) [have addObject:@(q + 1)]; }
    NSString *haveTxt = have.count ? [NSString stringWithFormat:@"Code đã có ảnh overlay: %@.\n", [have componentsJoinedByString:@", "]] : @"";
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Ảnh layer overlay" message:[haveTxt stringByAppendingString:@"Gán ảnh cho nhiều layer overlay của một code cùng lúc: nhập các layer, rồi chọn bấy nhiêu ảnh theo đúng thứ tự (ảnh 1 → layer đầu, ảnh 2 → layer kế…). Hoặc chọn \"Nhiều ảnh\": đưa tới 12 ảnh vào một kho, mỗi Scene tự lấy ngẫu nhiên 1 ảnh khác nhau cho layer đó. Phông xanh lá tự được cắt nền."] preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = @"tất cả"; tf.placeholder = [NSString stringWithFormat:@"Code số: 1, 2, 3 hoặc \"tất cả\" (1–%lu)", (unsigned long)[set[@"codes"] count]]; tf.keyboardType = UIKeyboardTypeDefault; tf.text = @"tất cả"; }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"Các layer overlay, ví dụ 3, 5, 8"; tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation; }];
    __weak UIAlertController *wac = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Mỗi ảnh một layer" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { LibPinGo(set, wac.textFields[0].text, wac.textFields[1].text, @"ovl", NO); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Nhiều ảnh, mỗi Scene một ảnh khác" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { LibPinGo(set, wac.textFields[0].text, wac.textFields[1].text, @"ovl", YES); }]];
    NDShowAlert(ac);
}
static void LibPinPicked(NSArray *imgs) {
    NSMutableDictionary *dr = gPinDraft; gPinDraft = nil;
    if (!imgs.count || !dr) return;
    NSMutableDictionary *set = dr[@"set"]; NSArray *selCodes = dr[@"codes"]; NSString *kind = dr[@"kind"]; NSArray *layers = dr[@"layers"];
    // ảnh thứ k gán cho layer thứ k (theo thứ tự chọn); ít ảnh hơn layer thì lặp lại từ đầu
    NSMutableArray *pngs = [NSMutableArray array];
    for (NSData *d in imgs) {
        UIImage *u = NormImage(d, 1600); if (u) u = NDKeyGreen(u);
        NSData *g = u ? UIImagePNGRepresentation(u) : nil; if (g) [pngs addObject:g];
    }
    if (!pngs.count) { QuickToast(@"Không đọc được ảnh"); return; }
    NSMutableDictionary *pins = [set[@"pins"] mutableCopy] ?: [NSMutableDictionary dictionary];
    for (NSString *code in selCodes) {
    NSMutableArray *arr = [NSMutableArray array];
    for (NSDictionary *p in LibPinsOf(set, code)) if (![layers containsObject:p[@"layer"]]) [arr addObject:p];
    BOOL pool = [dr[@"pool"] boolValue];
    for (NSUInteger li = 0; li < layers.count; li++) {
        NSNumber *n = layers[li]; NSMutableArray *files = [NSMutableArray array];
        for (NSDictionary *old in LibPinsOf(set, code)) if ([old[@"layer"] isEqual:n]) PinRemoveFiles(old);
        if (pool) {
            for (NSUInteger k = 0; k < pngs.count; k++) {
                NSString *file = [NSString stringWithFormat:@"%@_p%ld_%lu.png", ImgBase(code), (long)n.integerValue, (unsigned long)k];
                [pngs[k] writeToFile:PinPath(file) atomically:YES]; [files addObject:file];
            }
        } else {
            NSString *file = [NSString stringWithFormat:@"%@_p%ld.png", ImgBase(code), (long)n.integerValue];
            [pngs[li % pngs.count] writeToFile:PinPath(file) atomically:YES]; [files addObject:file];
        }
        [arr addObject:@{@"layer": n, @"kind": kind, @"files": files}];
    }
    pins[code] = arr; }
    set[@"pins"] = pins; LibSave();
    After(0.5, ^{ QuickToast([NSString stringWithFormat:@"Đã gán ảnh: %lu code · layer %@", (unsigned long)selCodes.count, [layers componentsJoinedByString:@", "]]); });
}
static void LibPinView(NSMutableDictionary *set) {
    NSArray *codes = set[@"codes"]; NSMutableArray *lines = [NSMutableArray array];
    for (NSUInteger i = 0; i < codes.count; i++) {
        NSArray *ps = LibPinsOf(set, codes[i]); if (!ps.count) continue;
        NSMutableArray *t = [NSMutableArray array];
        for (NSDictionary *p in ps) [t addObject:[NSString stringWithFormat:@"%@%@", p[@"layer"], PinFilesOf(p).count > 1 ? [NSString stringWithFormat:@" (%lu ảnh)", (unsigned long)PinFilesOf(p).count] : @""]];
        [lines addObject:[NSString stringWithFormat:@"Code %lu: layer %@", (unsigned long)i + 1, [t componentsJoinedByString:@", "]]];
    }
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Ảnh layer overlay" message:lines.count ? [lines componentsJoinedByString:@"\n"] : @"Chưa gán ảnh nào." preferredStyle:UIAlertControllerStyleAlert];
    if (lines.count) [ac addAction:[UIAlertAction actionWithTitle:@"Xóa tất cả ảnh đã gán" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        for (NSString *c in codes) for (NSDictionary *p in LibPinsOf(set, c)) PinRemoveFiles(p);
        [set removeObjectForKey:@"pins"]; LibSave(); QuickToast(@"Đã xóa");
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    NDShowAlert(ac);
}
// ---- Tạo gói .vscb để chia sẻ
static NSString *SafeName(NSString *n) {
    NSMutableString *o = [NSMutableString string];
    for (NSUInteger i = 0; i < n.length; i++) { unichar c = [n characterAtIndex:i]; if ([[NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|"] characterIsMember:c]) c = '_'; [o appendFormat:@"%C", c]; }
    return o.length ? o : @"pack";
}
static void LibExport(NSDictionary *set) {
    NSArray *codes = set[@"codes"]; if (!codes.count) return;
    NSMutableDictionary *qr = [NSMutableDictionary dictionary], *pre = [NSMutableDictionary dictionary], *pin = [NSMutableDictionary dictionary];
    for (NSString *c in codes) {
        NSData *q = [NSData dataWithContentsOfFile:ImgPath(c)]; if (q.length) qr[c] = q;
        NSData *p = CacheGet(c); if (p.length) pre[c] = p;
        NSMutableArray *pa = [NSMutableArray array];
        for (NSDictionary *e in LibPinsOf(set, c)) {
            NSMutableArray *ims = [NSMutableArray array];
            for (NSString *f in PinFilesOf(e)) { NSData *im = [NSData dataWithContentsOfFile:PinPath(f)]; if (im.length) [ims addObject:im]; }
            if (ims.count) [pa addObject:@{@"layer": e[@"layer"], @"kind": e[@"kind"] ?: @"ovl", @"imgs": ims}];
        }
        if (pa.count) pin[c] = pa;
    }
    NSDictionary *pk = @{@"magic": @"VSCB", @"ver": @1, @"name": set[@"name"] ?: @"Gói", @"codes": codes, @"qr": qr, @"presets": pre, @"pins": pin};
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:pk format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!data.length) { QuickToast(@"Không tạo được gói"); return; }
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[SafeName(set[@"name"]) stringByAppendingString:@".vscb"]];
    [data writeToFile:path atomically:YES];
    Log([NSString stringWithFormat:@"[lib] tạo gói %@ (%lu code, %lu preset, %lu KB)", path.lastPathComponent, (unsigned long)codes.count, (unsigned long)pre.count, (unsigned long)data.length / 1024]);
    UIViewController *t = TopVC(); if (!t) return;
    UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    if (av.popoverPresentationController) { av.popoverPresentationController.sourceView = t.view; av.popoverPresentationController.sourceRect = CGRectMake(t.view.bounds.size.width / 2, t.view.bounds.size.height / 2, 1, 1); }
    [t presentViewController:av animated:YES completion:nil];
}
static void LibImportPackData(NSData *data) {
    id j = data.length ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil] : nil;
    if (![j isKindOfClass:[NSDictionary class]] || ![j[@"magic"] isEqual:@"VSCB"] || ![j[@"codes"] isKindOfClass:[NSArray class]]) {
        [[NDUI shared] popupIcon:@"exclamationmark" title:@"Không phải gói .vscb" big:nil caption:nil lines:@[@"File này không đọc được. Hãy chọn đúng file gói."]]; return;
    }
    LibLoad();
    NSArray *codes = j[@"codes"]; NSDictionary *qr = j[@"qr"], *pre = j[@"presets"], *pin = j[@"pins"];
    NSMutableArray *okCodes = [NSMutableArray array]; NSMutableDictionary *pins = [NSMutableDictionary dictionary];
    for (NSString *c in codes) {
        if (![c isKindOfClass:[NSString class]] || !c.length) continue;
        [okCodes addObject:c];
        NSData *q = [qr isKindOfClass:[NSDictionary class]] ? qr[c] : nil; if ([q isKindOfClass:[NSData class]] && q.length) [q writeToFile:ImgPath(c) atomically:YES];
        NSData *p = [pre isKindOfClass:[NSDictionary class]] ? pre[c] : nil; if ([p isKindOfClass:[NSData class]] && p.length) CachePut(c, p);
        NSArray *pa = [pin isKindOfClass:[NSDictionary class]] ? pin[c] : nil; NSMutableArray *arr = [NSMutableArray array];
        if ([pa isKindOfClass:[NSArray class]]) for (NSDictionary *e in pa) {
            NSNumber *ly = e[@"layer"]; if (![ly isKindOfClass:[NSNumber class]]) continue;
            NSArray *ims = [e[@"imgs"] isKindOfClass:[NSArray class]] ? e[@"imgs"] : ([e[@"img"] isKindOfClass:[NSData class]] ? @[e[@"img"]] : @[]);
            NSMutableArray *files = [NSMutableArray array];
            for (NSUInteger k = 0; k < ims.count; k++) {
                if (![ims[k] isKindOfClass:[NSData class]]) continue;
                NSString *file = [NSString stringWithFormat:@"%@_p%ld_%lu.png", ImgBase(c), (long)ly.integerValue, (unsigned long)k];
                [ims[k] writeToFile:PinPath(file) atomically:YES]; [files addObject:file];
            }
            if (files.count) [arr addObject:@{@"layer": ly, @"kind": e[@"kind"] ?: @"ovl", @"files": files}];
        }
        if (arr.count) pins[c] = arr;
    }
    NSMutableDictionary *set = [@{@"name": [j[@"name"] isKindOfClass:[NSString class]] ? j[@"name"] : @"Gói", @"codes": okCodes, @"ts": @([[NSDate date] timeIntervalSince1970])} mutableCopy];
    if (pins.count) set[@"pins"] = pins;
    [gLib addObject:set]; LibSave();
    Log([NSString stringWithFormat:@"[lib] nhập gói '%@' (%lu code)", set[@"name"], (unsigned long)okCodes.count]);
    QuickToast([NSString stringWithFormat:@"Đã nhập gói \"%@\" · %lu code", set[@"name"], (unsigned long)okCodes.count]);
}
@interface NDDocPick : NSObject <UIDocumentPickerDelegate> @end
@implementation NDDocPick
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject; if (!u) return;
    BOOL sec = [u startAccessingSecurityScopedResource];
    NSData *d = [NSData dataWithContentsOfURL:u];
    if (sec) [u stopAccessingSecurityScopedResource];
    gDocDel = nil;
    After(0.3, ^{ LibImportPackData(d); });
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)c { gDocDel = nil; }
@end
static void LibImportPack(void) {
    Class dc = NSClassFromString(@"UIDocumentPickerViewController"); if (!dc) return;
    SEL ini = NSSelectorFromString(@"initWithDocumentTypes:inMode:");
    id dp = ((id (*)(id, SEL, NSArray *, NSInteger))objc_msgSend)([dc alloc], ini, @[@"public.data"], 0);
    if (!dp) { QuickToast(@"Không mở được bộ chọn file"); return; }
    gDocDel = [NDDocPick new]; ((UIDocumentPickerViewController *)dp).delegate = gDocDel;
    [TopVC() presentViewController:dp animated:YES completion:nil];
}
static void LibSetMenu(NSMutableDictionary *set) {
    NSUInteger np = 0; for (NSString *c in set[@"codes"]) np += LibPinsOf(set, c).count;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:set[@"name"] message:[NSString stringWithFormat:@"%lu code · %lu ảnh overlay", (unsigned long)[set[@"codes"] count], (unsigned long)np] preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [ac addAction:[UIAlertAction actionWithTitle:@"Nhập 1 code" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.2, ^{ LibSingleSet(set); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Nhập vào Scene" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { LibUse(set); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Ảnh overlay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.25, ^{ LibPinStart(set); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xem ảnh overlay" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.25, ^{ LibPinView(set); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Tạo gói .vscb" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.3, ^{ LibExport(set); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đổi tên" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        After(0.25, ^{ LibAsk(@"Đổi tên bộ code", nil, set[@"name"], @"Lưu", ^(NSString *n) { set[@"name"] = n; LibSave(); QuickToast(@"Đã đổi tên"); }); });
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Xóa bộ này" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [gLib removeObject:set]; LibSave();
        NSMutableSet *keep = [NSMutableSet set]; for (NSDictionary *o in gLib) [keep addObjectsFromArray:o[@"codes"]];
        { NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject; NSData *od = [NSData dataWithContentsOfFile:[doc stringByAppendingPathComponent:gLibKind ? @"ngduong_lib.json" : @"ngduong_lib2.json"]]; id oj = od ? [NSJSONSerialization JSONObjectWithData:od options:0 error:nil] : nil; if ([oj isKindOfClass:[NSArray class]]) for (id oe in oj) if ([oe isKindOfClass:[NSDictionary class]] && [oe[@"codes"] isKindOfClass:[NSArray class]]) [keep addObjectsFromArray:oe[@"codes"]]; }
        for (NSString *c in set[@"codes"]) if (![keep containsObject:c]) { for (NSDictionary *p in LibPinsOf(set, c)) PinRemoveFiles(p); ImgRemove(c); }
        QuickToast(@"Đã xóa bộ code");
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    NDShowAlert(ac);
}
static void LibOpen(void) {
    LibLoad();
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:(gLibKind ? @"Code lẻ" : @"Thư viện") message:gLib.count ? [NSString stringWithFormat:@"%lu bộ đã lưu · chọn để dùng", (unsigned long)gLib.count] : @"Chưa có bộ nào. Bấm \"Bộ mới\" rồi chọn ảnh QR, hoặc nhập gói .vscb." preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"＋ Bộ mới" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.25, ^{ PresentPicker(0, 7, YES); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Nhập gói" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.25, ^{ LibImportPack(); }); }]];
    for (NSMutableDictionary *set in [gLib copy])
        [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ · %lu code", set[@"name"], (unsigned long)[set[@"codes"] count]] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { After(0.2, ^{ LibSetMenu(set); }); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    NDShowAlert(ac);
}
static void LibOpenKind(int k) { if (gLibKind != k) { gLibKind = k; gLib = nil; } LibOpen(); }
static void LibPicked(NSArray *imgs) {
    LibLoad();
    NSMutableArray *codes = [NSMutableArray array], *datas = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set]; NSUInteger bad = 0;
    for (NSData *d in imgs) {
        NSString *c = ReadCode(d);
        if (!c) { bad++; continue; }
        if ([seen containsObject:c]) continue;
        [seen addObject:c]; [codes addObject:c]; [datas addObject:d];
    }
    Log([NSString stringWithFormat:@"[lib] chọn %lu ảnh, đọc được %lu code, lỗi %lu", (unsigned long)imgs.count, (unsigned long)codes.count, (unsigned long)bad]);
    WaitFor(^BOOL{ return ![TopVC() isKindOfClass:NSClassFromString(@"PHPickerViewController")] && !TopVC().isBeingDismissed; }, 2.0, ^(BOOL ok) {
        After(0.3, ^{
            if (!codes.count) { [[NDUI shared] popupIcon:@"exclamationmark" title:@"Không đọc được QR" big:nil caption:nil lines:@[@"Hãy chọn lại các ảnh QR Video Star."]]; return; }
            LibAsk(@"Lưu bộ code", [NSString stringWithFormat:@"%lu code%@. Đặt tên để lần sau dùng lại.", (unsigned long)codes.count, bad ? [NSString stringWithFormat:@" (bỏ %lu ảnh lỗi)", (unsigned long)bad] : @""],
                   [NSString stringWithFormat:@"Bộ %lu", (unsigned long)gLib.count + 1], @"Lưu", ^(NSString *name) {
                for (NSUInteger i = 0; i < codes.count; i++) SaveImg(codes[i], datas[i]);
                [gLib addObject:[@{@"name": name, @"codes": codes, @"ts": @([[NSDate date] timeIntervalSince1970])} mutableCopy]]; LibSave();
                QuickToast([NSString stringWithFormat:@"Đã lưu bộ \"%@\"", name]);
            });
        });
    });
}

static void BgAlert(NSString *title, NSString *msg, NSArray *labels, NSArray *styles, void (^pick)(NSInteger)) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    for (NSUInteger i = 0; i < labels.count; i++) {
        UIAlertActionStyle st = styles ? (UIAlertActionStyle)[styles[i] integerValue] : UIAlertActionStyleDefault;
        [ac addAction:[UIAlertAction actionWithTitle:labels[i] style:st handler:^(UIAlertAction *a) { if (pick) pick((NSInteger)i); }]];
    }
    NDShowAlert(ac);
}
static void BgAskText(NSString *title, NSString *msg, NSString *def, NSString *ph, NSString *ok, void (^go)(NSString *)) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    ac.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; ac.view.tintColor = [UIColor colorWithRed:1 green:0.62 blue:0.78 alpha:1];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = def; tf.placeholder = ph; tf.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    __weak UIAlertController *wac = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:ok style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        go([wac.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"");
    }]];
    NDShowAlert(ac);
}

#pragma mark - Nhập 1 code từ Thư viện code vào Scene đang mở (nút trong Multi-Layer)
static void LibSingleImport(NSMutableDictionary *set, NSInteger idx, BOOL rep) {
    NSArray *codes = set[@"codes"]; if (idx < 0 || idx >= (NSInteger)codes.count) return;
    NSString *code = codes[idx]; UIViewController *wiz = FindWiz();
    if (!wiz) { QuickToast(@"Mở Multi-Layer (màn Hợp nhất) rồi thử lại"); return; }
    NSData *img = [NSData dataWithContentsOfFile:ImgPath(code)];
    if (!img.length) { QuickToast(@"Code này chưa có ảnh QR trong thư viện"); return; }
    NSMutableArray *pins = [NSMutableArray array];
    for (NSDictionary *p in LibPinsOf(set, code)) {
        NSMutableArray *ims = [NSMutableArray array];
        for (NSString *f in PinFilesOf(p)) { UIImage *u = [UIImage imageWithContentsOfFile:PinPath(f)]; if (u) [ims addObject:u]; }
        if (ims.count) [pins addObject:@{@"layer": p[@"layer"], @"imgs": ims, @"kind": p[@"kind"] ?: @"ovl", @"key": [NSString stringWithFormat:@"%@|%@", code, p[@"layer"]]}];
    }
    Log([NSString stringWithFormat:@"[lib1] bộ '%@' code %ld/%lu: %@", set[@"name"], (long)idx + 1, (unsigned long)codes.count, code]);
    gBulk = YES; gBulkCancel = NO; AlertWatch(YES);
    NSMutableSet *sk = [NSMutableSet set]; for (NSDictionary *p in pins) [sk addObject:p[@"layer"]]; gPinSkip = pins.count ? sk : nil;
    ImportOne(wiz, img, code, ^(BOOL ok, NSString *why) {
        gBulk = NO; AlertWatch(NO); gBulkWiz = nil; gPinSkip = nil;
        if (!ok) { Log([NSString stringWithFormat:@"[lib1] lỗi: %@", why]); QuickToast([@"Nhập chưa được: " stringByAppendingString:why ?: @""]); return; }
        set[@"next"] = @((idx + 1) % (NSInteger)codes.count); LibSave();
        NDDetectNote(wiz, Num(wiz, @"sceneIndex") + 1);
        void (^fin)(void) = ^{ NDRefreshPreview(); QuickToast([NSString stringWithFormat:@"Đã nhập code %ld/%lu", (long)idx + 1, (unsigned long)codes.count]); if (rep) After(0.5, ^{ StartReplace(); }); };
        id eng = pins.count ? FindEngine(wiz) : nil;
        if (eng) After(0.1, ^{ ApplyPins(eng, pins, fin); }); else fin();
    });
}
static void LibSingleSet(NSMutableDictionary *set) {
    NSArray *codes = set[@"codes"]; NSInteger n = (NSInteger)codes.count; if (!n) return;
    NSInteger nx = [set[@"next"] integerValue]; if (nx < 0 || nx >= n) nx = 0;
    BgAlert(set[@"name"], [NSString stringWithFormat:@"%ld code · tiếp theo là code %ld", (long)n, (long)nx + 1],
            @[[NSString stringWithFormat:@"Nhập code %ld", (long)nx + 1], [NSString stringWithFormat:@"Nhập code %ld + thay media", (long)nx + 1], @"Chọn số code…", @"Về code 1", @"Đóng"], @[@0, @0, @0, @0, @1], ^(NSInteger k) {
        if (k == 0) LibSingleImport(set, nx, NO);
        else if (k == 1) LibSingleImport(set, nx, YES);
        else if (k == 2) After(0.25, ^{ BgAskText(set[@"name"], [NSString stringWithFormat:@"Gõ số code (1–%ld).", (long)n], @"", @"Số code", @"Nhập", ^(NSString *t) { NSInteger v = t.integerValue; if (v >= 1 && v <= n) LibSingleImport(set, v - 1, NO); else QuickToast(@"Số code không hợp lệ"); }); });
        else if (k == 3) { set[@"next"] = @0; LibSave(); QuickToast(@"Đã về code 1"); }
    });
}
static void LibSingleOpen(void) {
    if (gLibKind != 1) { gLibKind = 1; gLib = nil; }
    LibLoad(); NSArray *sets = [gLib copy];
    if (!sets.count) { QuickToast(@"Code lẻ trống. Mở menu → Code lẻ → Bộ mới"); return; }
    NSMutableArray *labels = [NSMutableArray array], *styles = [NSMutableArray array];
    for (NSDictionary *st in sets) { [labels addObject:[NSString stringWithFormat:@"%@ · %lu code", st[@"name"], (unsigned long)[st[@"codes"] count]]]; [styles addObject:@0]; }
    [labels addObject:@"Đóng"]; [styles addObject:@1];
    BgAlert(@"Nhập 1 code", @"Chọn bộ code trong thư viện", labels, styles, ^(NSInteger k) { if (k >= 0 && k < (NSInteger)sets.count) After(0.2, ^{ LibSingleSet((NSMutableDictionary *)sets[k]); }); });
}
static void BulkBegin(void) {
    gPinMap = nil; gSceneList = nil;
    PresentPicker(30, 0, YES);   // vào thẳng bộ chọn ảnh QR
}
static void ScanBegin(void) { PresentPicker(50, 1, NO); }
static void ScanHistory(NSArray *imgs) {
    NDUI *ui = [NDUI shared];
    static NSDateFormatter *df; if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"dd/MM HH:mm"; }
    NSMutableArray *lines = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set];
    NSUInteger used = 0, fresh = 0, dup = 0, bad = 0, i = 0;
    for (NSData *d in imgs) {
        i++;
        NSString *code = ReadCode(d), *ln;
        if (!code) { bad++; ln = [NSString stringWithFormat:@"%lu. ✗ Không đọc được QR", (unsigned long)i]; }
        else {
            NSDictionary *e = HistFind(code);
            if (e) { used++; ln = [NSString stringWithFormat:@"%lu. ✓ Đã nhập %@ · Scene %@ · %@", (unsigned long)i, [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:[e[@"ts"] doubleValue]]], e[@"scene"], code]; }
            else if ([seen containsObject:code]) { dup++; ln = [NSString stringWithFormat:@"%lu. = Trùng trong lượt này · %@", (unsigned long)i, code]; }
            else { fresh++; ln = [NSString stringWithFormat:@"%lu. ● Mới, chưa nhập · %@", (unsigned long)i, code]; }
            [seen addObject:code];
        }
        if (lines.count < 10) [lines addObject:ln];
    }
    if (imgs.count > 10) [lines addObject:[NSString stringWithFormat:@"… và %lu ảnh nữa", (unsigned long)(imgs.count - 10)]];
    [lines insertObject:[NSString stringWithFormat:@"%lu ảnh: %lu mới · %lu đã nhập · %lu trùng · %lu lỗi", (unsigned long)imgs.count, (unsigned long)fresh, (unsigned long)used, (unsigned long)dup, (unsigned long)bad] atIndex:0];
    [ui popupIcon:@"magnifyingglass" title:@"Kết quả dò ảnh QR" big:[NSString stringWithFormat:@"%lu", (unsigned long)used] caption:@"ảnh đã nhập trước đó" lines:lines];
}

#pragma mark - Thay media bằng bảng của app
static void ArmDone(NSDictionary *r) {
    SetProg(nil);
    NSUInteger n = [r[@"done"] count];
    QuickToast(n ? [NSString stringWithFormat:@"Đã thay %lu layer", (unsigned long)n] : @"Không có layer để thay");
}
static void ReplacePicked(NSArray *imgs) {
    NDUI *ui = [NDUI shared];
    UIViewController *wiz = FindWiz();
    if (!wiz) { [ui popupIcon:@"exclamationmark" title:@"Multi-Layer đã đóng" big:nil caption:nil lines:@[@"Hãy mở lại Scene Multi-Layer rồi thử lại."]]; return; }
    UIImage *im = imgs.firstObject ? NormImage(imgs.firstObject, 2160) : nil;
    if (!im) { [ui popupIcon:@"exclamationmark" title:@"Không đọc được ảnh" big:nil caption:nil lines:@[@"Hãy chọn ảnh khác."]]; return; }
    id eng = FindEngine(wiz);
    if (!eng || !o_setup) { [ui popupIcon:@"exclamationmark" title:@"Chưa thay được" big:nil caption:nil lines:@[@"Không tìm thấy engine Multi-Layer của app (phiên bản khác?). Mở Thông tin → Nhật ký."]]; return; }
    FillLayersAsync(eng, im, ULLONG_MAX, 0, NO, StepGap(), ^(NSDictionary *r) {
        Log([NSString stringWithFormat:@"[replace] %@", r]);
        ArmDone(r);
    });
}
static void StartReplace(void) {
    NDUI *ui = [NDUI shared];
    UIViewController *wiz = FindWiz();
    if (!wiz) { [ui popupIcon:@"exclamationmark" title:@"Chưa mở Multi-Layer" big:nil caption:nil lines:@[@"Hãy mở một Scene Multi-Layer rồi bấm lại."]]; return; }
    if (!gSetupHooked) { [ui popupIcon:@"exclamationmark" title:@"Chưa thay được" big:nil caption:nil lines:@[@"Không tìm thấy hàm thay ảnh của app (phiên bản khác?). Mở Thông tin → Nhật ký."]]; return; }
    gArm = YES; gFilling = NO; gBulkCancel = NO; gCapCB = nil;
    NSInteger sess = ++gArmSession;
    SetProg(@"Chọn ảnh hoặc video ở bảng của Video Star\nTool sẽ thay hết các layer còn lại");
    OpenAppPicker(wiz);
    After(150, ^{ if (gArm && sess == gArmSession) { gArm = NO; SetProg(nil); } });
}

#pragma mark - Intro đen trắng · hoa rơi 3D
static UIImage *GlyphImage(NSString *g, CGFloat sz, UIColor *c) {
    NSDictionary *at = @{NSFontAttributeName: [UIFont systemFontOfSize:sz weight:UIFontWeightBold], NSForegroundColorAttributeName: c};
    CGSize gs = [g sizeWithAttributes:at]; gs = CGSizeMake(ceil(gs.width) + 2, ceil(gs.height) + 2);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:gs] imageWithActions:^(UIGraphicsImageRendererContext *x) { [g drawAtPoint:CGPointMake(1, 1) withAttributes:at]; }];
}
static UIImage *CosmosBG(CGSize sz) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 2; f.opaque = YES;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:f] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef g = rc.CGContext; CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
        CGContextSetGrayFillColor(g, 0.012, 1); CGContextFillRect(g, CGRectMake(0, 0, sz.width, sz.height));
        CGFloat nb[4][4] = {{0.78, 0.30, 330, 0.14}, {0.18, 0.55, 300, 0.10}, {0.9, 0.85, 360, 0.11}, {0.4, 0.95, 260, 0.07}};
        for (int k = 0; k < 4; k++) {
            CGFloat comps[4] = {1, nb[k][3], 1, 0}; CGFloat locs[2] = {0, 1};
            CGGradientRef gr = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
            CGPoint c = CGPointMake(sz.width * nb[k][0], sz.height * nb[k][1]);
            CGContextDrawRadialGradient(g, gr, c, 0, c, nb[k][2], 0); CGGradientRelease(gr);
        }
        srand(20261118);
        for (int i = 0; i < 190; i++) {
            CGFloat x = rand() % (int)sz.width, y = rand() % (int)sz.height, r = 0.35 + (rand() % 100) / 100.0 * 0.9, a = 0.25 + (rand() % 75) / 100.0;
            CGContextSetGrayFillColor(g, 1, a); CGContextFillEllipseInRect(g, CGRectMake(x - r, y - r, r * 2, r * 2));
        }
        for (int i = 0; i < 9; i++) { // sao sáng có tia
            CGFloat x = 20 + rand() % (int)(sz.width - 40), y = 20 + rand() % (int)(sz.height - 40), L = 5 + rand() % 7;
            CGFloat comps[4] = {1, 0.5, 1, 0}; CGFloat locs[2] = {0, 1}; CGGradientRef gr = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
            CGContextDrawRadialGradient(g, gr, CGPointMake(x, y), 0, CGPointMake(x, y), L * 1.3, 0); CGGradientRelease(gr);
            CGContextSetGrayStrokeColor(g, 1, 0.7); CGContextSetLineWidth(g, 0.6);
            CGContextMoveToPoint(g, x - L, y); CGContextAddLineToPoint(g, x + L, y); CGContextMoveToPoint(g, x, y - L); CGContextAddLineToPoint(g, x, y + L); CGContextStrokePath(g);
            CGContextSetGrayFillColor(g, 1, 1); CGContextFillEllipseInRect(g, CGRectMake(x - 1.2, y - 1.2, 2.4, 2.4));
        }
        CGColorSpaceRelease(cs);
    }];
}
static UIImage *OrbitImage(CGFloat S) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 2; f.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S) format:f] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef g = rc.CGContext; CGContextTranslateCTM(g, S / 2, S / 2); CGContextRotateCTM(g, -0.42);
        CGFloat rs[5] = {0.16, 0.27, 0.38, 0.5, 0.62};
        for (int k = 0; k < 5; k++) {
            CGFloat a = S * rs[k], b = a * 0.34; CGContextSetGrayStrokeColor(g, 1, 0.55 - k * 0.08); CGContextSetLineWidth(g, k == 2 ? 1.3 : 0.7);
            CGContextStrokeEllipseInRect(g, CGRectMake(-a, -b, 2 * a, 2 * b));
            CGFloat ang = 0.9 + k * 1.3, px = a * cos(ang), py = b * sin(ang), pr = 1.6 + (k % 3) * 1.1;
            CGContextSetShadowWithColor(g, CGSizeZero, 6, UIColor.blackColor.CGColor);
            CGContextSetGrayFillColor(g, 1, 0.95); CGContextFillEllipseInRect(g, CGRectMake(px - pr, py - pr, pr * 2, pr * 2));
            CGContextSetShadowWithColor(g, CGSizeZero, 0, NULL);
        }
    }];
}
static UIImage *BlackHoleImage(CGFloat S) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.scale = 2; f.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S) format:f] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef g = rc.CGContext; CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray(); CGPoint c = CGPointMake(S / 2, S / 2); CGFloat R = S * 0.21;
        CGFloat comps[4] = {1, 0.42, 1, 0}; CGFloat locs[2] = {0, 1}; CGGradientRef gr = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
        CGContextDrawRadialGradient(g, gr, c, R * 0.9, c, S * 0.5, 0); CGGradientRelease(gr); CGColorSpaceRelease(cs);
        CGContextSaveGState(g); CGContextSetShadowWithColor(g, CGSizeZero, 9, UIColor.blackColor.CGColor);
        CGContextSetGrayStrokeColor(g, 1, 0.55); CGContextSetLineWidth(g, 2.2);
        CGContextStrokeEllipseInRect(g, CGRectMake(c.x - S * 0.46, c.y - R * 0.34, S * 0.92, R * 0.68));
        CGContextSetLineWidth(g, 1); CGContextSetGrayStrokeColor(g, 1, 0.4);
        CGContextStrokeEllipseInRect(g, CGRectMake(c.x - S * 0.38, c.y - R * 0.22, S * 0.76, R * 0.44));
        CGContextRestoreGState(g);
        CGContextSetGrayFillColor(g, 0, 1); CGContextFillEllipseInRect(g, CGRectMake(c.x - R, c.y - R, R * 2, R * 2));
        CGContextSaveGState(g); CGContextSetShadowWithColor(g, CGSizeZero, 10, UIColor.blackColor.CGColor);
        CGContextSetGrayStrokeColor(g, 1, 0.97); CGContextSetLineWidth(g, 2.6);
        CGContextStrokeEllipseInRect(g, CGRectMake(c.x - R - 1, c.y - R - 1, R * 2 + 2, R * 2 + 2)); CGContextRestoreGState(g);
    }];
}
static UIBezierPath *StarPath(CGFloat r) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    for (int i = 0; i < 10; i++) {
        CGFloat a = -M_PI_2 + i * M_PI / 5, rr = (i % 2 == 0) ? r : r * 0.46;
        CGPoint pt = CGPointMake(r + cos(a) * rr, r + sin(a) * rr);
        if (i == 0) [p moveToPoint:pt]; else [p addLineToPoint:pt];
    }
    [p closePath]; return p;
}
// Ngôi sao xoay 3D, vẽ bằng code, góc bo tròn
static UIView *StarView(CGFloat size, UIColor *fill) {
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size, size)]; v.userInteractionEnabled = NO;
    CATransform3D persp = CATransform3DIdentity; persp.m34 = -1.0 / 260; v.layer.sublayerTransform = persp;
    CAShapeLayer *sl = [CAShapeLayer layer]; CGFloat r = size / 2 - 1.5; sl.frame = CGRectMake(1.5, 1.5, r * 2, r * 2);
    sl.path = StarPath(r).CGPath; sl.fillColor = fill.CGColor; sl.strokeColor = fill.CGColor; sl.lineWidth = 2.6; sl.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:sl];
    CABasicAnimation *ry = [CABasicAnimation animationWithKeyPath:@"transform.rotation.y"]; ry.fromValue = @0; ry.toValue = @(2 * M_PI); ry.duration = 3.4; ry.repeatCount = HUGE_VALF; [sl addAnimation:ry forKey:@"ry"];
    CABasicAnimation *rz = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"]; rz.fromValue = @(-0.18); rz.toValue = @(0.18); rz.duration = 1.7; rz.autoreverses = YES; rz.repeatCount = HUGE_VALF; rz.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [sl addAnimation:rz forKey:@"rz"];
    return v;
}
// Gợn nước lan ra tại điểm chạm
static void Ripple(UIView *host, CGPoint at) {
    for (int k = 0; k < 2; k++) {
        CAShapeLayer *r = [CAShapeLayer layer]; r.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(-6, -6, 12, 12)].CGPath;
        r.position = at; r.fillColor = nil; r.strokeColor = UIColor.blackColor.CGColor; r.lineWidth = 1.5; r.opacity = 0; [host.layer addSublayer:r];
        CABasicAnimation *sc = [CABasicAnimation animationWithKeyPath:@"transform.scale"]; sc.fromValue = @0.3; sc.toValue = @(k ? 9 : 6);
        CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"]; op.fromValue = @(k ? 0.35 : 0.7); op.toValue = @0;
        CAAnimationGroup *g = [CAAnimationGroup animation]; g.animations = @[sc, op]; g.duration = 0.8 + 0.2 * k; g.beginTime = CACurrentMediaTime() + 0.09 * k;
        g.fillMode = kCAFillModeBackwards; g.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [CATransaction begin]; [CATransaction setCompletionBlock:^{ [r removeFromSuperlayer]; }]; [r addAnimation:g forKey:@"rp"]; [CATransaction commit];
    }
}
static void ShootingStar(CALayer *host, CGSize sz) {
    CAShapeLayer *l = [CAShapeLayer layer]; UIBezierPath *p = [UIBezierPath bezierPath]; [p moveToPoint:CGPointZero]; [p addLineToPoint:CGPointMake(70, 24)];
    l.path = p.CGPath; l.strokeColor = UIColor.blackColor.CGColor; l.lineWidth = 1.4; l.lineCap = kCALineCapRound; l.opacity = 0;
    l.shadowColor = UIColor.blackColor.CGColor; l.shadowRadius = 5; l.shadowOpacity = 1; l.shadowOffset = CGSizeZero;
    CGFloat x = 20 + arc4random_uniform((uint32_t)MAX(sz.width * 0.5, (CGFloat)40)), y = 10 + arc4random_uniform(150); l.frame = CGRectMake(x, y, 70, 24);
    [host addSublayer:l];
    CABasicAnimation *mv = [CABasicAnimation animationWithKeyPath:@"transform.translation"]; mv.fromValue = [NSValue valueWithCGSize:CGSizeZero]; mv.toValue = [NSValue valueWithCGSize:CGSizeMake(190, 66)];
    CAKeyframeAnimation *op = [CAKeyframeAnimation animationWithKeyPath:@"opacity"]; op.values = @[@0, @1, @0]; op.keyTimes = @[@0, @0.2, @1];
    CAAnimationGroup *gp = [CAAnimationGroup animation]; gp.animations = @[mv, op]; gp.duration = 0.9; gp.removedOnCompletion = YES;
    [l addAnimation:gp forKey:@"s"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [l removeFromSuperlayer]; });
}
static CALayer *AddCosmos(CALayer *parent, CGSize sz) {
    CALayer *bg = [CALayer layer]; bg.frame = CGRectMake(0, 0, sz.width, sz.height); bg.contents = (id)CosmosBG(sz).CGImage; bg.opacity = 0.97; [parent insertSublayer:bg atIndex:0];
    CGFloat OS = 400; CALayer *orb = [CALayer layer]; orb.bounds = CGRectMake(0, 0, OS, OS); orb.position = CGPointMake(sz.width * 0.74, 170); orb.contents = (id)OrbitImage(OS).CGImage; orb.opacity = 0.85; [parent addSublayer:orb];
    CABasicAnimation *rot = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"]; rot.fromValue = @0; rot.toValue = @(2 * M_PI); rot.duration = 140; rot.repeatCount = HUGE_VALF; [orb addAnimation:rot forKey:@"rot"];
    CGFloat BS = 230; CALayer *bh = [CALayer layer]; bh.bounds = CGRectMake(0, 0, BS, BS); bh.position = CGPointMake(sz.width - 52, 28); bh.contents = (id)BlackHoleImage(BS).CGImage; [parent addSublayer:bh];
    CABasicAnimation *pu = [CABasicAnimation animationWithKeyPath:@"opacity"]; pu.fromValue = @0.75; pu.toValue = @1; pu.duration = 2.4; pu.autoreverses = YES; pu.repeatCount = HUGE_VALF; [bh addAnimation:pu forKey:@"pu"];
    CAEmitterLayer *em = [CAEmitterLayer layer]; em.frame = CGRectMake(0, 0, sz.width, sz.height);
    em.emitterShape = kCAEmitterLayerRectangle; em.emitterPosition = CGPointMake(sz.width / 2, sz.height / 2); em.emitterSize = sz;
    CAEmitterCell *tw = [CAEmitterCell emitterCell]; tw.contents = (id)GlyphImage(@"✦", 14, UIColor.blackColor).CGImage;
    tw.birthRate = 7; tw.lifetime = 3.2; tw.lifetimeRange = 1.4; tw.velocity = 3; tw.scale = 0.2; tw.scaleRange = 0.18; tw.alphaRange = 0.4; tw.alphaSpeed = -0.28; tw.scaleSpeed = 0.03;
    CAEmitterCell *dr = [CAEmitterCell emitterCell]; dr.contents = (id)GlyphImage(@"•", 10, UIColor.blackColor).CGImage;
    dr.birthRate = 3; dr.lifetime = 9; dr.velocity = 7; dr.velocityRange = 6; dr.emissionLongitude = -M_PI_2; dr.emissionRange = M_PI; dr.scale = 0.18; dr.scaleRange = 0.12; dr.alphaSpeed = -0.1; dr.color = [UIColor colorWithWhite:1 alpha:0.7].CGColor;
    em.emitterCells = @[tw, dr]; [parent addSublayer:em];
    [NSTimer scheduledTimerWithTimeInterval:3.8 repeats:YES block:^(NSTimer *t) { if (!parent.superlayer) { [t invalidate]; return; } ShootingStar(parent, sz); }];
    return em;
}
static CALayer *AddHeartLayer(CALayer *parent, CGSize sz) {
    CAEmitterLayer *em = [CAEmitterLayer layer]; em.frame = CGRectMake(0, 0, sz.width, sz.height);
    em.emitterShape = kCAEmitterLayerLine; em.emitterPosition = CGPointMake(sz.width / 2, sz.height + 10); em.emitterSize = CGSizeMake(sz.width, 1);
    NSArray *gl = @[@"♥", @"✦", @"♥", @"✿"]; NSArray *cols = @[Pink(), [UIColor colorWithRed:0.78 green:0.65 blue:1 alpha:1], [UIColor colorWithRed:1 green:0.8 blue:0.9 alpha:1], [UIColor colorWithRed:0.8 green:0.75 blue:1 alpha:1]];
    NSMutableArray *cells = [NSMutableArray array];
    for (NSUInteger i = 0; i < gl.count; i++) {
        CAEmitterCell *c = [CAEmitterCell emitterCell];
        c.contents = (id)GlyphImage(gl[i], 22, cols[i]).CGImage;
        c.birthRate = 0.45; c.lifetime = 9; c.velocity = 34; c.velocityRange = 14; c.emissionLongitude = -M_PI_2; c.emissionRange = 0.4;
        c.scale = 0.5; c.scaleRange = 0.35; c.alphaSpeed = -0.09; c.color = [UIColor colorWithWhite:1 alpha:0.55].CGColor; c.spin = 0.25; c.spinRange = 0.5;
        [cells addObject:c];
    }
    em.emitterCells = cells; [parent addSublayer:em]; return em;
}
static UIImage *PetalImage(CGFloat gray, int variant) {
    CGSize sz = CGSizeMake(60, 90);
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.opaque = NO; f.scale = 2;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGContextRef g = c.CGContext; CGFloat w = sz.width, h = sz.height;
        UIBezierPath *p = [UIBezierPath bezierPath];
        [p moveToPoint:CGPointMake(w / 2, h - 2)];
        [p addCurveToPoint:CGPointMake(w / 2, 2) controlPoint1:CGPointMake(-8 + variant * 4, h * 0.62) controlPoint2:CGPointMake(w * 0.1, h * 0.1)];
        [p addCurveToPoint:CGPointMake(w / 2, h - 2) controlPoint1:CGPointMake(w * 0.9, h * 0.1) controlPoint2:CGPointMake(w + 8 - variant * 4, h * 0.62)];
        [p closePath];
        CGContextSaveGState(g); [p addClip];
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
        CGFloat cols[4] = {1.0, 1.0, gray, 1.0};
        CGGradientRef gr = CGGradientCreateWithColorComponents(cs, cols, NULL, 2);
        CGContextDrawLinearGradient(g, gr, CGPointMake(w / 2, 0), CGPointMake(w / 2, h), 0);
        CGGradientRelease(gr); CGColorSpaceRelease(cs);
        CGContextRestoreGState(g);
        UIBezierPath *v = [UIBezierPath bezierPath]; [v moveToPoint:CGPointMake(w / 2, h * 0.9)]; [v addLineToPoint:CGPointMake(w / 2, h * 0.2)];
        v.lineWidth = 0.8; [[UIColor colorWithWhite:0.3 alpha:0.35] setStroke]; [v stroke];
    }];
}
static CALayer *AddPetalLayer(CALayer *parent, CGSize sz, int count, CGFloat minW, CGFloat maxW, CGFloat opMul) {
    CALayer *pl = [CALayer layer]; pl.frame = CGRectMake(0, 0, sz.width, sz.height); [parent addSublayer:pl];
    UIImage *imgs[3] = {PetalImage(0.55, 0), PetalImage(0.72, 1), PetalImage(0.88, 2)};
    CFTimeInterval now = [pl convertTime:CACurrentMediaTime() fromLayer:nil];
    for (int i = 0; i < count; i++) {
        CGFloat z = (CGFloat)drand48(); z = z * z * 0.4 + z * 0.6;
        CGFloat pw = minW + z * (maxW - minW), ph = pw * 1.5;
        CALayer *p = [CALayer layer]; p.bounds = CGRectMake(0, 0, pw, ph);
        p.contents = (id)imgs[i % 3].CGImage; p.opacity = (0.3 + 0.7 * z) * opMul;
        p.shadowColor = UIColor.blackColor.CGColor; p.shadowRadius = 2 + z * 5; p.shadowOpacity = 0.4 + 0.4 * z; p.shadowOffset = CGSizeZero; p.doubleSided = YES;
        CFTimeInterval dur = 10.0 - z * 4.5;
        CGFloat x0 = drand48() * (sz.width + 40) - 20, sway = 12 + drand48() * 40, ph0 = drand48() * 6.28, fr = 1.0 + drand48() * 1.6;
        NSMutableArray *pos = [NSMutableArray array]; int N = 12;
        for (int k = 0; k <= N; k++) { CGFloat t = (CGFloat)k / N; [pos addObject:[NSValue valueWithCGPoint:CGPointMake(x0 + sway * sin(ph0 + t * fr * 6.28) + t * 24, -40 + t * (sz.height + 80))]]; }
        CAKeyframeAnimation *pa = [CAKeyframeAnimation animationWithKeyPath:@"position"]; pa.values = pos; pa.calculationMode = kCAAnimationCubic; pa.duration = dur;
        NSMutableArray *rot = [NSMutableArray array];
        CGFloat ax = drand48() * 6.28, ay = drand48() * 6.28, az = drand48() * 6.28;
        CGFloat sx = (drand48() < 0.5 ? -1 : 1) * (1.5 + drand48() * 2.5), sy = (drand48() < 0.5 ? -1 : 1) * (1.5 + drand48() * 2.5), szz = (drand48() < 0.5 ? -1 : 1) * (0.5 + drand48());
        int M = 16;
        for (int k = 0; k <= M; k++) {
            CGFloat t = (CGFloat)k / M * 6.28;
            CATransform3D tr = CATransform3DIdentity; tr.m34 = -1.0 / 420;
            tr = CATransform3DRotate(tr, ax + sx * t, 1, 0, 0); tr = CATransform3DRotate(tr, ay + sy * t, 0, 1, 0); tr = CATransform3DRotate(tr, az + szz * t, 0, 0, 1);
            [rot addObject:[NSValue valueWithCATransform3D:tr]];
        }
        CAKeyframeAnimation *ra = [CAKeyframeAnimation animationWithKeyPath:@"transform"]; ra.values = rot; ra.duration = dur;
        CAAnimationGroup *grp = [CAAnimationGroup animation]; grp.animations = @[pa, ra]; grp.duration = dur; grp.repeatCount = HUGE_VALF; grp.beginTime = now - drand48() * dur;
        p.position = CGPointMake(x0, -40); [p addAnimation:grp forKey:@"fall"]; [pl addSublayer:p];
    }
    return pl;
}
static NSAttributedString *IntroText(NSString *t, CGFloat sz, UIFontWeight wt, CGFloat kern, CGFloat white) {
    return [[NSAttributedString alloc] initWithString:t attributes:@{NSFontAttributeName: F(sz, wt), NSKernAttributeName: @(kern), NSForegroundColorAttributeName: W(white)}];
}
static UIImage *BlurredImage(UIImage *img, CGFloat radius) {
    CIImage *ci = [CIImage imageWithCGImage:img.CGImage]; if (!ci) return img;
    CIFilter *f = [CIFilter filterWithName:@"CIGaussianBlur"]; [f setValue:ci forKey:kCIInputImageKey]; [f setValue:@(radius) forKey:kCIInputRadiusKey];
    CIImage *o = [f.outputImage imageByCroppingToRect:ci.extent];
    CIContext *cx = [CIContext contextWithOptions:nil]; CGImageRef cg = [cx createCGImage:o fromRect:ci.extent]; if (!cg) return img;
    UIImage *r = [UIImage imageWithCGImage:cg scale:img.scale orientation:UIImageOrientationUp]; CGImageRelease(cg); return r;
}
static UIImage *DotImage(void) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat defaultFormat]; f.opaque = NO; f.scale = 2;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(10, 10) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGContextRef g = c.CGContext; CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray(); CGFloat cols[4] = {1, 1, 1, 0};
        CGGradientRef gr = CGGradientCreateWithColorComponents(cs, cols, NULL, 2);
        CGContextDrawRadialGradient(g, gr, CGPointMake(5, 5), 0, CGPointMake(5, 5), 5, 0); CGGradientRelease(gr); CGColorSpaceRelease(cs);
    }];
}
static CAShapeLayer *RingLayer(CGFloat r, CGFloat lw, NSArray *dash, CGFloat alpha) {
    CAShapeLayer *l = [CAShapeLayer layer]; l.bounds = CGRectMake(0, 0, r * 2, r * 2);
    l.path = [UIBezierPath bezierPathWithOvalInRect:l.bounds].CGPath; l.fillColor = nil; l.strokeColor = W(alpha).CGColor; l.lineWidth = lw; l.lineDashPattern = dash; l.lineCap = kCALineCapRound;
    return l;
}
static void ShowIntroOld(void) {
    UIWindow *w = KeyWindow(); if (!w || gIntro) return;
    CGFloat W2 = w.bounds.size.width, H2 = w.bounds.size.height;
    UIButton *v = [UIButton buttonWithType:UIButtonTypeCustom]; v.frame = w.bounds; v.backgroundColor = UIColor.whiteColor;
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; gIntro = v;
    __block BOOL closing = NO;
    UIView *flash = [[UIView alloc] initWithFrame:w.bounds]; flash.backgroundColor = Pink(); flash.alpha = 0; flash.userInteractionEnabled = NO;
    void (^dismiss)(void) = ^{
        if (closing) return; closing = YES;
        [UIView animateWithDuration:0.18 animations:^{ flash.alpha = 0.28; } completion:^(BOOL f0) {
            [UIView animateWithDuration:0.75 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ flash.alpha = 0; v.alpha = 0; v.transform = CGAffineTransformMakeScale(1.18, 1.18); } completion:^(BOOL f) { [v removeFromSuperview]; gIntro = nil; }];
        }];
    };
    NDAdd(v, ^(UIAction *a) { dismiss(); });
    CGPoint ec = CGPointMake(W2 / 2, H2 / 2 - 118);

    // vầng sáng nhịp thở
    CAGradientLayer *glow = [CAGradientLayer layer]; glow.type = kCAGradientLayerRadial;
    glow.frame = CGRectMake(W2 / 2 - 300, H2 / 2 - 360, 600, 600);
    glow.colors = @[(id)W(0.28).CGColor, (id)W(0.0).CGColor]; glow.startPoint = CGPointMake(0.5, 0.5); glow.endPoint = CGPointMake(1, 1);
    [v.layer addSublayer:glow];
    CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"]; pulse.fromValue = @0.3; pulse.toValue = @1; pulse.duration = 1.8; pulse.autoreverses = YES; pulse.repeatCount = HUGE_VALF;
    pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [glow addAnimation:pulse forKey:@"p"];

    // bụi sáng bay lên
    UIGraphicsImageRendererFormat *df = [UIGraphicsImageRendererFormat defaultFormat]; df.opaque = NO; df.scale = 2;
    UIImage *dot = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 8) format:df] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray(); CGFloat cols[4] = {1, 1, 1, 0};
        CGGradientRef gr = CGGradientCreateWithColorComponents(cs, cols, NULL, 2);
        CGContextDrawRadialGradient(c.CGContext, gr, CGPointMake(4, 4), 0, CGPointMake(4, 4), 4, 0);
        CGGradientRelease(gr); CGColorSpaceRelease(cs);
    }];
    CAEmitterLayer *em = [CAEmitterLayer layer]; em.frame = v.bounds; em.emitterShape = kCAEmitterLayerLine; em.emitterPosition = CGPointMake(W2 / 2, H2 + 10); em.emitterSize = CGSizeMake(W2, 1);
    CAEmitterCell *ec1 = [CAEmitterCell emitterCell]; ec1.contents = (id)dot.CGImage; ec1.birthRate = 14; ec1.lifetime = 9; ec1.velocity = 38; ec1.velocityRange = 26;
    ec1.emissionLongitude = -M_PI_2; ec1.emissionRange = 0.5; ec1.scale = 0.9; ec1.scaleRange = 0.7; ec1.alphaRange = 0.5; ec1.alphaSpeed = -0.08; ec1.spin = 0.4; ec1.spinRange = 1;
    em.emitterCells = @[ec1]; [v.layer addSublayer:em];

    // hoa rơi 3D
    CALayer *pl = [CALayer layer]; pl.frame = v.bounds; [v.layer addSublayer:pl];
    UIImage *imgs[3] = {PetalImage(0.55, 0), PetalImage(0.72, 1), PetalImage(0.88, 2)};
    CFTimeInterval now = [pl convertTime:CACurrentMediaTime() fromLayer:nil];
    for (int i = 0; i < 46; i++) {
        CGFloat z = (CGFloat)drand48(); z = z * z * 0.4 + z * 0.6;
        CGFloat pw = 9 + z * 30, ph = pw * 1.5;
        CALayer *p = [CALayer layer]; p.bounds = CGRectMake(0, 0, pw, ph);
        p.contents = (id)imgs[i % 3].CGImage; p.opacity = 0.3 + 0.7 * z;
        p.shadowColor = UIColor.blackColor.CGColor; p.shadowRadius = 3 + z * 7; p.shadowOpacity = 0.45 + 0.45 * z; p.shadowOffset = CGSizeZero; p.doubleSided = YES;
        CFTimeInterval dur = 9.0 - z * 4.5;
        CGFloat x0 = drand48() * (W2 + 60) - 30, sway = 16 + drand48() * 56, ph0 = drand48() * 6.28, fr = 1.0 + drand48() * 1.8;
        NSMutableArray *pos = [NSMutableArray array]; int N = 14;
        for (int k = 0; k <= N; k++) { CGFloat t = (CGFloat)k / N; [pos addObject:[NSValue valueWithCGPoint:CGPointMake(x0 + sway * sin(ph0 + t * fr * 6.28) + t * 30, -60 + t * (H2 + 120))]]; }
        CAKeyframeAnimation *pa = [CAKeyframeAnimation animationWithKeyPath:@"position"]; pa.values = pos; pa.calculationMode = kCAAnimationCubic; pa.duration = dur;
        NSMutableArray *rot = [NSMutableArray array];
        CGFloat ax = drand48() * 6.28, ay = drand48() * 6.28, az = drand48() * 6.28;
        CGFloat sx = (drand48() < 0.5 ? -1 : 1) * (1.5 + drand48() * 2.5), sy = (drand48() < 0.5 ? -1 : 1) * (1.5 + drand48() * 2.5), sz = (drand48() < 0.5 ? -1 : 1) * (0.5 + drand48());
        int M = 18;
        for (int k = 0; k <= M; k++) {
            CGFloat t = (CGFloat)k / M * 6.28;
            CATransform3D tr = CATransform3DIdentity; tr.m34 = -1.0 / 420;
            tr = CATransform3DRotate(tr, ax + sx * t, 1, 0, 0); tr = CATransform3DRotate(tr, ay + sy * t, 0, 1, 0); tr = CATransform3DRotate(tr, az + sz * t, 0, 0, 1);
            [rot addObject:[NSValue valueWithCATransform3D:tr]];
        }
        CAKeyframeAnimation *ra = [CAKeyframeAnimation animationWithKeyPath:@"transform"]; ra.values = rot; ra.duration = dur;
        CAAnimationGroup *grp = [CAAnimationGroup animation]; grp.animations = @[pa, ra]; grp.duration = dur; grp.repeatCount = HUGE_VALF; grp.beginTime = now - drand48() * dur;
        p.position = CGPointMake(x0, -60); [p addAnimation:grp forKey:@"fall"]; [pl addSublayer:p];
    }

    // vignette
    CAGradientLayer *vg = [CAGradientLayer layer]; vg.type = kCAGradientLayerRadial; vg.frame = v.bounds;
    vg.colors = @[(id)K(0).CGColor, (id)K(0).CGColor, (id)K(0.88).CGColor]; vg.locations = @[@0, @0.5, @1]; vg.startPoint = CGPointMake(0.5, 0.5); vg.endPoint = CGPointMake(1.1, 1.1);
    [v.layer addSublayer:vg];

    // huy hiệu: vòng sáng tự vẽ + vòng đứt quay ngược + ND
    CAShapeLayer *ring = [CAShapeLayer layer]; ring.frame = CGRectMake(ec.x - 46, ec.y - 46, 92, 92);
    ring.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 2, 88, 88)].CGPath; ring.fillColor = nil; ring.strokeColor = W(0.95).CGColor; ring.lineWidth = 1.6; ring.lineCap = kCALineCapRound;
    ring.shadowColor = UIColor.blackColor.CGColor; ring.shadowRadius = 8; ring.shadowOpacity = 0.9; ring.shadowOffset = CGSizeZero; ring.strokeEnd = 0; [v.layer addSublayer:ring];
    CABasicAnimation *draw = [CABasicAnimation animationWithKeyPath:@"strokeEnd"]; draw.fromValue = @0; draw.toValue = @1; draw.duration = 1.3; draw.beginTime = CACurrentMediaTime() + 0.2; draw.fillMode = kCAFillModeBoth; draw.removedOnCompletion = NO;
    draw.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; [ring addAnimation:draw forKey:@"d"];
    CAShapeLayer *dash = [CAShapeLayer layer]; dash.frame = CGRectMake(ec.x - 58, ec.y - 58, 116, 116);
    dash.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 2, 112, 112)].CGPath; dash.fillColor = nil; dash.strokeColor = W(0.5).CGColor; dash.lineWidth = 1.2; dash.lineDashPattern = @[@2, @9]; dash.lineCap = kCALineCapRound; dash.opacity = 0;
    [v.layer addSublayer:dash];
    CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"]; spin.fromValue = @0; spin.toValue = @(-6.2832); spin.duration = 9; spin.repeatCount = HUGE_VALF; [dash addAnimation:spin forKey:@"s"];
    CABasicAnimation *dIn = [CABasicAnimation animationWithKeyPath:@"opacity"]; dIn.fromValue = @0; dIn.toValue = @1; dIn.duration = 0.8; dIn.beginTime = CACurrentMediaTime() + 1.0; dIn.fillMode = kCAFillModeBoth; dIn.removedOnCompletion = NO; [dash addAnimation:dIn forKey:@"i"];
    UILabel *nd = [UILabel new]; nd.attributedText = IntroText(@"ND", 30, UIFontWeightHeavy, 3, 1); [nd sizeToFit]; nd.center = CGPointMake(ec.x + 1.5, ec.y); nd.alpha = 0;
    nd.layer.shadowColor = UIColor.blackColor.CGColor; nd.layer.shadowRadius = 10; nd.layer.shadowOpacity = 0.8; nd.layer.shadowOffset = CGSizeZero; [v addSubview:nd];
    [UIView animateWithDuration:0.8 delay:0.9 options:0 animations:^{ nd.alpha = 1; } completion:nil];

    // chữ ngduong rơi vào từng chữ + sóng sáng chạy qua
    NSString *name = @"ngduong."; UIFont *tf = F(52, UIFontWeightHeavy); CGFloat kern = 9, total = 0, wd[16];
    for (NSUInteger i = 0; i < name.length; i++) { wd[i] = [[name substringWithRange:NSMakeRange(i, 1)] sizeWithAttributes:@{NSFontAttributeName: tf}].width + kern; total += wd[i]; }
    CGFloat x = (W2 - total + kern) / 2, ty = H2 / 2 + 22;
    for (NSUInteger i = 0; i < name.length; i++) {
        UILabel *l = [UILabel new]; l.attributedText = IntroText([name substringWithRange:NSMakeRange(i, 1)], 52, UIFontWeightHeavy, 0, 1); [l sizeToFit];
        l.center = CGPointMake(x + l.bounds.size.width / 2, ty); x += wd[i]; l.alpha = 0;
        l.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(1.7, 1.7), CGAffineTransformMakeTranslation(0, -46));
        l.layer.shadowColor = UIColor.blackColor.CGColor; l.layer.shadowRadius = 6; l.layer.shadowOpacity = 0.7; l.layer.shadowOffset = CGSizeZero; [v addSubview:l];
        [UIView animateWithDuration:0.9 delay:0.7 + i * 0.09 usingSpringWithDamping:0.62 initialSpringVelocity:0.5 options:0 animations:^{ l.alpha = 1; l.transform = CGAffineTransformIdentity; } completion:nil];
        CABasicAnimation *wave = [CABasicAnimation animationWithKeyPath:@"shadowRadius"]; wave.fromValue = @4; wave.toValue = @26; wave.duration = 0.7; wave.autoreverses = YES; wave.repeatCount = HUGE_VALF;
        wave.beginTime = CACurrentMediaTime() + 2.0 + i * 0.13; wave.fillMode = kCAFillModeBackwards; [l.layer addAnimation:wave forKey:@"w"];
    }
    UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(W2 / 2, ty + 42, 0, 1.5)]; ln.backgroundColor = W(0.9); ln.layer.shadowColor = UIColor.blackColor.CGColor; ln.layer.shadowRadius = 6; ln.layer.shadowOpacity = 1; ln.layer.shadowOffset = CGSizeZero; [v addSubview:ln];
    UILabel *sub = [UILabel new]; sub.attributedText = IntroText(@"VIDEO STAR  ·  TOOL", 12, UIFontWeightSemibold, 6, 0.62); [sub sizeToFit]; sub.center = CGPointMake(W2 / 2 + 3, ty + 68); sub.alpha = 0; [v addSubview:sub];

    // thanh tiến trình + trạng thái
    CGFloat by = H2 - w.safeAreaInsets.bottom - 92;
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(W2 / 2 - 80, by, 160, 2)]; bar.backgroundColor = W(0.14); bar.layer.cornerRadius = 1; bar.alpha = 0; [v addSubview:bar];
    UIView *fill = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 2)]; fill.backgroundColor = Pink(); fill.layer.cornerRadius = 1; fill.layer.shadowColor = UIColor.blackColor.CGColor; fill.layer.shadowRadius = 5; fill.layer.shadowOpacity = 1; fill.layer.shadowOffset = CGSizeZero; [bar addSubview:fill];
    UILabel *st = [UILabel new]; st.attributedText = IntroText(@"ĐANG KHỞI ĐỘNG", 10, UIFontWeightSemibold, 3.5, 0.5); [st sizeToFit]; st.center = CGPointMake(W2 / 2 + 2, by + 22); st.alpha = 0; [v addSubview:st];
    UILabel *cr = [UILabel new]; cr.attributedText = IntroText(@"Ng Hoang Minh Duong  ·  Painuzz", 11, UIFontWeightMedium, 1.5, 0.36); [cr sizeToFit]; cr.center = CGPointMake(W2 / 2, H2 - w.safeAreaInsets.bottom - 34); cr.alpha = 0; [v addSubview:cr];
    [v addSubview:flash];

    v.alpha = 0; [w addSubview:v];
    [UIView animateWithDuration:0.5 animations:^{ v.alpha = 1; }];
    [UIView animateWithDuration:0.9 delay:1.5 options:UIViewAnimationOptionCurveEaseOut animations:^{ ln.frame = CGRectMake(W2 / 2 - 76, ty + 42, 152, 1.5); } completion:nil];
    [UIView animateWithDuration:0.8 delay:1.7 options:0 animations:^{ sub.alpha = 1; cr.alpha = 1; bar.alpha = 1; st.alpha = 1; } completion:nil];
    [UIView animateWithDuration:3.0 delay:1.9 options:UIViewAnimationOptionCurveEaseInOut animations:^{ fill.frame = CGRectMake(0, 0, 160, 2); } completion:nil];
    After(5.0, ^{ if (closing) return; st.attributedText = IntroText(@"SẴN SÀNG", 10, UIFontWeightHeavy, 3.5, 1); [st sizeToFit]; st.center = CGPointMake(W2 / 2 + 2, by + 22); });
    After(5.5, ^{ dismiss(); });
}

#pragma mark - Khung hình 120 / 144 fps
static BOOL gFpsOK = NO; static int gFdLog = 0;
static NSInteger (*o_selIdx)(id, SEL);
static IMP o_segChg, o_fd;
// App (code Swift trong module chính) chỉ biết 5 mức 24/25/30/50/60: nếu đang chọn ô 120/144 thì báo cho app là ô 60 để không lệch chỉ số
static NSInteger h_selIdx(id self, SEL _cmd) {
    NSInteger r = o_selIdx(self, _cmd);
    if (r >= 5) {
        Dl_info di;
        if (dladdr(__builtin_return_address(0), &di) && di.dli_fname && !strstr(di.dli_fname, "/System/Library/") && !strstr(di.dli_fname, "/usr/lib/")) return 4;
    }
    return r;
}
static void h_segChg(id self, SEL _cmd) {
    NSInteger r = o_selIdx(self, @selector(selectedSegmentIndex));
    gWantFPS = r == 5 ? 120 : (r == 6 ? 144 : 0);
    Log([NSString stringWithFormat:@"[fps] chọn ô %ld -> %d fps", (long)r, gWantFPS]);
    ((void (*)(id, SEL))o_segChg)(self, _cmd);
    if (r >= 5) ((UISegmentedControl *)self).selectedSegmentIndex = r; // giữ hiển thị đúng ô 120/144
}
// Mọi composition video mới có frameDuration chuẩn sẽ được đổi sang 120/144 fps
static void h_fd(id self, SEL _cmd, CMTime t) {
    if (gWantFPS > 0 && t.value > 0 && t.timescale > 0) {
        double f = (double)t.timescale / (double)t.value;
        if (fabs(f - 24) < 0.01 || fabs(f - 25) < 0.01 || fabs(f - 30) < 0.01 || fabs(f - 50) < 0.01 || fabs(f - 60) < 0.01) {
            if (gFdLog++ < 6) Log([NSString stringWithFormat:@"[fps] frameDuration %.0f -> %d fps", f, gWantFPS]);
            t = CMTimeMake(1, gWantFPS); gFdHits++;
        }
    }
    ((void (*)(id, SEL, CMTime))o_fd)(self, _cmd, t);
}
static void FpsInstall(void) {
    if (gFpsOK) return;
    Class pc = objc_getClass("Video_Star.VSFrameRatePicker");
    if (pc && !o_selIdx) {
        o_selIdx = (NSInteger (*)(id, SEL))class_getMethodImplementation([UISegmentedControl class], @selector(selectedSegmentIndex));
        class_addMethod(pc, @selector(selectedSegmentIndex), (IMP)h_selIdx, "q16@0:8");
        HookQR("Video_Star.VSFrameRatePicker", @"segmentChanged", "v16@0:8", (IMP)h_segChg, &o_segChg);
    }
    HookQR("AVMutableVideoComposition", @"setFrameDuration:", NULL, (IMP)h_fd, &o_fd);
    gFpsOK = pc && o_segChg && o_fd;
    Log([NSString stringWithFormat:@"[fps] hook: picker=%d segChg=%d frameDuration=%d", pc != nil, o_segChg != NULL, o_fd != NULL]);
}
static void FpsScan(UIView *v, int d) {
    if (!v || d > 16) return;
    Class pc = objc_getClass("Video_Star.VSFrameRatePicker");
    if (pc && [v isKindOfClass:pc]) {
        UISegmentedControl *sc = (UISegmentedControl *)v;
        if (sc.numberOfSegments == 5 && [[sc titleForSegmentAtIndex:0] isEqualToString:@"24"]) {
            FpsInstall();
            [sc insertSegmentWithTitle:@"120" atIndex:5 animated:NO]; [sc insertSegmentWithTitle:@"144" atIndex:6 animated:NO];
            if (gWantFPS == 120) sc.selectedSegmentIndex = 5; else if (gWantFPS == 144) sc.selectedSegmentIndex = 6;
            Log(@"[fps] đã thêm ô 120 / 144 vào bảng Dự án Mới");
        }
        return;
    }
    for (UIView *sv in v.subviews) FpsScan(sv, d + 1);
}

// Intro vũ trụ: bay tốc độ ánh sáng -> hố đen -> sóng xung kích -> ngôi sao xoay -> tên hiện từng chữ
// Bảng trạng thái khi app đang xuất video (phát hiện qua exportProgress: của VideoReviewEditVC)
static UIView *gExBanner; static UILabel *gExT, *gExS; static CAShapeLayer *gExBar; static CFAbsoluteTime gExLast;
static UILabel *FindExportLabel(UIView *v, int d) {
    if (!v || d > 14 || v == gExBanner || v.hidden || v.alpha < 0.05) return nil;
    if ([v isKindOfClass:[UILabel class]]) { NSString *t = [[(UILabel *)v text] lowercaseString]; if ([t isEqualToString:@"xuất video"] || [t isEqualToString:@"tạo video"] || [t isEqualToString:@"exporting video"]) return (UILabel *)v; }
    for (UIView *c in v.subviews) { UILabel *r = FindExportLabel(c, d + 1); if (r) return r; }
    return nil;
}
static UIProgressView *FindProgressView(UIView *v, int d) {
    if (!v || d > 14 || v == gExBanner) return nil;
    if ([v isKindOfClass:[UIProgressView class]]) return (UIProgressView *)v;
    for (UIView *c in v.subviews) { UIProgressView *r = FindProgressView(c, d + 1); if (r) return r; }
    return nil;
}
static int gExMiss;
static void ExportScan(void) {
    UILabel *hit = nil; UIView *host = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) { hit = FindExportLabel(w, 0); if (hit) { host = w; break; } }
    if (hit) { gExMiss = 0; UIProgressView *pv = FindProgressView(host, 0); ExportBannerUpdate(pv ? pv.progress : -1); }
    else if (gExBanner && ++gExMiss >= 4) { gExMiss = 0; ExportBannerHide(); }
}
static void ExportBannerHide(void) {
    UIView *b = gExBanner; if (!b) { gFdHits = 0; return; } gExBanner = nil; gFdHits = 0;
    [UIView animateWithDuration:0.35 animations:^{ b.alpha = 0; b.transform = CGAffineTransformMakeTranslation(0, -24); } completion:^(BOOL f) { [b removeFromSuperview]; }];
}
static void ExportBannerUpdate(float p) {
    UIWindow *w = KeyWindow(); if (!w) return;
    gExLast = CFAbsoluteTimeGetCurrent();
    if (!gExBanner) {
        CGFloat bw = MIN(w.bounds.size.width - 28, (CGFloat)360), bh = 64;
        UIView *b = [[UIView alloc] initWithFrame:CGRectMake((w.bounds.size.width - bw) / 2, w.safeAreaInsets.top + 8, bw, bh)];
        b.backgroundColor = GK(0.5); b.layer.cornerRadius = 22; b.layer.borderWidth = 1; b.layer.borderColor = GW(0.35).CGColor; Glow(b.layer, 16, 0.5); b.userInteractionEnabled = NO;
        UIView *st = StarView(30, [UIColor colorWithWhite:1 alpha:0.9]); st.center = CGPointMake(34, bh / 2); [b addSubview:st];
        gExT = Lbl(@"", F(15, UIFontWeightHeavy), GI(), CGRectMake(62, 10, bw - 80, 20)); gExT.adjustsFontSizeToFitWidth = YES; gExT.minimumScaleFactor = 0.7; [b addSubview:gExT];
        gExS = Lbl(@"", F(11.5, UIFontWeightMedium), GW(0.65), CGRectMake(62, 31, bw - 80, 16)); gExS.adjustsFontSizeToFitWidth = YES; gExS.minimumScaleFactor = 0.7; [b addSubview:gExS];
        UIView *tr = [[UIView alloc] initWithFrame:CGRectMake(62, bh - 12, bw - 84, 3)]; tr.backgroundColor = GW(0.15); tr.layer.cornerRadius = 1.5; [b addSubview:tr];
        gExBar = [CAShapeLayer layer]; gExBar.frame = tr.frame; gExBar.backgroundColor = UIColor.blackColor.CGColor; gExBar.cornerRadius = 1.5; gExBar.anchorPoint = CGPointMake(0, 0.5); gExBar.position = CGPointMake(tr.frame.origin.x, tr.frame.origin.y + 1.5); [b.layer addSublayer:gExBar];
        b.alpha = 0; b.transform = CGAffineTransformMakeTranslation(0, -24); [w addSubview:b]; gExBanner = b;
        [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.75 initialSpringVelocity:0.5 options:0 animations:^{ b.alpha = 1; b.transform = CGAffineTransformIdentity; } completion:nil];
        // phòng khi app không gọi exportComplete: tự ẩn nếu 8 giây không có tiến độ mới
        [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *t) { if (!gExBanner || gExBanner != b) { [t invalidate]; return; } if (CFAbsoluteTimeGetCurrent() - gExLast > 8) { [t invalidate]; ExportBannerHide(); } }];
    }
    [w bringSubviewToFront:gExBanner];
    gExT.text = gWantFPS ? [NSString stringWithFormat:@"Đang xuất video · %d fps", gWantFPS] : @"Đang xuất video";
    NSString *pcs = p >= 0 ? [NSString stringWithFormat:@"%d%%", (int)(p * 100)] : @"đang chạy";
    gExS.text = gWantFPS ? (gFdHits > 0 ? [NSString stringWithFormat:@"✓ Đã ép %d fps · %@", gWantFPS, pcs] : [NSString stringWithFormat:@"Chưa áp được %d fps (xem Nhật ký) · %@", gWantFPS, pcs]) : [NSString stringWithFormat:@"FPS theo dự án · %@", pcs];
    [CATransaction begin]; [CATransaction setAnimationDuration:0.25]; gExBar.transform = CATransform3DMakeScale(p >= 0 ? MAX(0.001, MIN(1.0, (double)p)) : 0.35, 1, 1); [CATransaction commit];
}
// Âm thanh intro (tự tổng hợp, khớp từng nhịp): gió vút -> bùm trầm -> chuông pha lê -> tiếng ting từng chữ -> thảm nhạc nhẹ
static SystemSoundID gIntroSnd; static BOOL gIntroSndInit;
static void IntroSound(void) {
    if (!gSoundOn) return;
    if (!gIntroSndInit) {
        gIntroSndInit = YES;
        const double sr = 22050, dur = 3.8; int n = (int)(sr * dur); NSMutableData *pcm = [NSMutableData dataWithLength:n * 2]; int16_t *o = pcm.mutableBytes;
        static const double nt[9][2] = {{0.30, 1046.5}, {0.52, 1318.5}, {0.74, 1568.0}, {0.96, 2093.0}, {1.40, 1568.0}, {1.62, 1318.5}, {1.84, 1568.0}, {2.06, 2093.0}, {2.28, 2637.0}};
        for (int i = 0; i < n; i++) {
            double t = i / sr, x = 0;
            for (int k = 0; k < 9; k++) { double tk = t - nt[k][0]; if (tk > 0 && tk < 1.6) { double f = nt[k][1] * 0.5, env = (1 - exp(-tk * 500)) * exp(-tk * 3.2); x += (sin(2 * M_PI * f * tk) + 0.35 * sin(2 * M_PI * f * 2.76 * tk) * exp(-tk * 9)) * env * 0.15; } }
            if (t > 0.2) { double pe = MIN(1.0, (t - 0.2) * 1.5) * (t > 3.0 ? MAX(0.0, 1 - (t - 3.0) / 0.8) : 1.0); x += (sin(2 * M_PI * 130.81 * t) * 0.6 + sin(2 * M_PI * 164.81 * t) * 0.45 + sin(2 * M_PI * 196.0 * t) * 0.35) * pe * 0.06; }
            if (x > 1) x = 1; else if (x < -1) x = -1;
            o[i] = (int16_t)(x * 0.9 * 32767);
        }
        NSMutableData *w = [NSMutableData data]; uint32_t dl = (uint32_t)pcm.length, rl = 36 + dl, sr32 = (uint32_t)sr, br = sr32 * 2; uint16_t fm = 1, ch = 1, ba = 2, bp = 16; uint32_t sixteen = 16;
        [w appendBytes:"RIFF" length:4]; [w appendBytes:&rl length:4]; [w appendBytes:"WAVEfmt " length:8]; [w appendBytes:&sixteen length:4];
        [w appendBytes:&fm length:2]; [w appendBytes:&ch length:2]; [w appendBytes:&sr32 length:4]; [w appendBytes:&br length:4]; [w appendBytes:&ba length:2]; [w appendBytes:&bp length:2];
        [w appendBytes:"data" length:4]; [w appendBytes:&dl length:4]; [w appendData:pcm];
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ndintro.wav"]; [w writeToFile:path atomically:YES];
        AudioServicesCreateSystemSoundID((__bridge CFURLRef)[NSURL fileURLWithPath:path], &gIntroSnd);
    }
    if (gIntroSnd) AudioServicesPlaySystemSound(gIntroSnd);
}
static void ShowIntroCosmic(void) {
    UIWindow *w = KeyWindow(); if (!w || gIntro) return;
    IntroSound();
    CGFloat W2 = w.bounds.size.width, H2 = w.bounds.size.height; CGPoint ctr = CGPointMake(W2 / 2, H2 / 2 - 40);
    UIButton *v = [UIButton buttonWithType:UIButtonTypeCustom]; v.frame = w.bounds; v.backgroundColor = UIColor.whiteColor; v.clipsToBounds = YES;
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; gIntro = v;
    [w addSubview:v];
    __block BOOL closing = NO;
    void (^dismiss)(void) = ^{
        if (closing) return; closing = YES; if (gIntroSnd) AudioServicesDisposeSystemSoundID(gIntroSnd), gIntroSnd = 0, gIntroSndInit = YES;
        [UIView animateWithDuration:0.7 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ v.alpha = 0; v.transform = CGAffineTransformMakeScale(1.25, 1.25); } completion:^(BOOL f) { [v removeFromSuperview]; gIntro = nil; }];
    };
    NDAdd(v, ^(UIAction *a) { dismiss(); });
    // 1) sao bay tốc độ ánh sáng từ tâm
    CAEmitterLayer *warp = [CAEmitterLayer layer]; warp.frame = v.bounds; warp.emitterShape = kCAEmitterLayerPoint; warp.emitterPosition = ctr; warp.renderMode = kCAEmitterLayerAdditive;
    CAEmitterCell *wc = [CAEmitterCell emitterCell]; wc.contents = (id)GlyphImage(@"•", 12, UIColor.blackColor).CGImage;
    wc.birthRate = 700; wc.lifetime = 1.3; wc.lifetimeRange = 0.4; wc.velocity = 280; wc.velocityRange = 140; wc.emissionRange = 2 * M_PI; wc.scale = 0.05; wc.scaleSpeed = 0.55; wc.scaleRange = 0.04; wc.alphaSpeed = -0.35;
    wc.yAcceleration = 0; wc.color = UIColor.blackColor.CGColor;
    warp.emitterCells = @[wc]; warp.birthRate = 0; [v.layer addSublayer:warp];
    // 1) hạt sao bị hút vào tâm (nội phá), sau đó bùng nổ ra ngoài
    for (int i = 0; i < 90; i++) {
        CALayer *d = [CALayer layer]; CGFloat dz = 2 + arc4random_uniform(30) / 10.0; d.bounds = CGRectMake(0, 0, dz, dz); d.cornerRadius = dz / 2; d.backgroundColor = UIColor.blackColor.CGColor; d.position = ctr; d.opacity = 0;
        CGFloat ang = arc4random_uniform(6283) / 1000.0, R = MAX(W2, H2) * (0.55 + arc4random_uniform(40) / 100.0); CGPoint p0 = CGPointMake(ctr.x + cos(ang) * R, ctr.y + sin(ang) * R);
        CABasicAnimation *mv = [CABasicAnimation animationWithKeyPath:@"position"]; mv.fromValue = [NSValue valueWithCGPoint:p0]; mv.toValue = [NSValue valueWithCGPoint:ctr];
        CAKeyframeAnimation *op = [CAKeyframeAnimation animationWithKeyPath:@"opacity"]; op.values = @[@0, @1, @1, @0]; op.keyTimes = @[@0, @0.2, @0.85, @1];
        CAAnimationGroup *g = [CAAnimationGroup animation]; g.animations = @[mv, op]; g.duration = 0.9 + arc4random_uniform(40) / 100.0; g.beginTime = CACurrentMediaTime() + arc4random_uniform(40) / 100.0;
        g.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn]; g.fillMode = kCAFillModeBackwards; [v.layer addSublayer:d]; [d addAnimation:g forKey:@"in"];
        After(2.2, ^{ [d removeFromSuperlayer]; });
    }
    // sao nền nhấp nháy
    CAEmitterLayer *tw = [CAEmitterLayer layer]; tw.frame = v.bounds; tw.emitterShape = kCAEmitterLayerRectangle; tw.emitterPosition = CGPointMake(W2 / 2, H2 / 2); tw.emitterSize = v.bounds.size;
    CAEmitterCell *tc = [CAEmitterCell emitterCell]; tc.contents = (id)GlyphImage(@"✦", 14, UIColor.blackColor).CGImage; tc.birthRate = 9; tc.lifetime = 2.6; tc.lifetimeRange = 1; tc.scale = 0.2; tc.scaleRange = 0.2; tc.alphaSpeed = -0.35; tc.alphaRange = 0.3;
    tw.emitterCells = @[tc]; tw.opacity = 0; [v.layer addSublayer:tw];
    // 2) hố đen
    CGFloat BS = MIN(W2 * 1.15, (CGFloat)460);
    UIImageView *bh = [[UIImageView alloc] initWithImage:BlackHoleImage(BS)]; bh.frame = CGRectMake(0, 0, BS, BS); bh.center = ctr; bh.alpha = 0; bh.transform = CGAffineTransformMakeScale(0.2, 0.2); [v addSubview:bh];
    // 4) ngôi sao xoay
    UIView *st = StarView(66, UIColor.blackColor); st.center = ctr; st.alpha = 0; st.transform = CGAffineTransformMakeScale(0.01, 0.01); st.layer.shadowColor = UIColor.blackColor.CGColor; st.layer.shadowRadius = 18; st.layer.shadowOpacity = 0.9; st.layer.shadowOffset = CGSizeZero; [v addSubview:st];
    // 5) chữ ngduong hiện từng chữ
    NSString *name = NDNAME; UIFont *nf = F(27, UIFontWeightHeavy); CGFloat kern = 3;
    NSDictionary *at = @{NSFontAttributeName: nf, NSKernAttributeName: @(kern), NSForegroundColorAttributeName: UIColor.blackColor};
    CGFloat tw2 = [[[NSAttributedString alloc] initWithString:name attributes:at] size].width, x0 = (W2 - tw2 + kern) / 2, ty = ctr.y + BS * 0.34 + 10, cx = x0;
    NSMutableArray *letters = [NSMutableArray array];
    for (NSUInteger i = 0; i < name.length; i++) {
        NSAttributedString *ch = [[NSAttributedString alloc] initWithString:[name substringWithRange:NSMakeRange(i, 1)] attributes:at]; CGSize cs = ch.size;
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(cx, ty, cs.width + 2, cs.height)]; l.attributedText = ch; l.alpha = 0; l.transform = CGAffineTransformMakeTranslation(0, 18);
        l.layer.shadowColor = UIColor.blackColor.CGColor; l.layer.shadowRadius = 10; l.layer.shadowOpacity = 0.8; l.layer.shadowOffset = CGSizeZero; [v addSubview:l]; [letters addObject:l]; cx += cs.width;
    }
    UILabel *sub = [[UILabel alloc] init]; sub.attributedText = [[NSAttributedString alloc] initWithString:@"VIDEO STAR TOOL" attributes:@{NSFontAttributeName: F(11, UIFontWeightSemibold), NSKernAttributeName: @4, NSForegroundColorAttributeName: W(0.6)}];
    [sub sizeToFit]; sub.center = CGPointMake(W2 / 2 + 2, ty + 54); sub.alpha = 0; [v addSubview:sub];
    UILabel *hint = Lbl(@"chạm để bỏ qua", F(10.5, UIFontWeightMedium), W(0.3), CGRectMake(0, H2 - 60, W2, 14)); hint.textAlignment = NSTextAlignmentCenter; [v addSubview:hint];

    After(0.5, ^{ [UIView animateWithDuration:1.1 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{ bh.alpha = 1; bh.transform = CGAffineTransformIdentity; } completion:nil];
        CABasicAnimation *rot = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"]; rot.toValue = @(2 * M_PI); rot.duration = 90; rot.repeatCount = HUGE_VALF; [bh.layer addAnimation:rot forKey:@"r"]; });
    After(1.3, ^{ if (closing) return; warp.birthRate = 1; After(0.4, ^{ warp.birthRate = 0; }); tw.opacity = 1;
        UIView *fl = [[UIView alloc] initWithFrame:v.bounds]; fl.backgroundColor = UIColor.blackColor; fl.alpha = 0.35; fl.userInteractionEnabled = NO; [v insertSubview:fl aboveSubview:bh];
        [UIView animateWithDuration:0.6 animations:^{ fl.alpha = 0; } completion:^(BOOL f) { [fl removeFromSuperview]; }];
        Ripple(v, ctr); After(0.2, ^{ Ripple(v, ctr); }); After(0.4, ^{ Ripple(v, ctr); });
        [UIView animateWithDuration:0.9 delay:0 usingSpringWithDamping:0.55 initialSpringVelocity:0.8 options:0 animations:^{ st.alpha = 1; st.transform = CGAffineTransformIdentity; } completion:nil]; });
    After(2.0, ^{ if (closing) return; for (NSUInteger i = 0; i < letters.count; i++) { UILabel *l = letters[i];
            [UIView animateWithDuration:0.55 delay:0.09 * i options:UIViewAnimationOptionCurveEaseOut animations:^{ l.alpha = 1; l.transform = CGAffineTransformIdentity; } completion:nil]; }
        [UIView animateWithDuration:0.8 delay:0.9 options:0 animations:^{ sub.alpha = 1; } completion:nil]; });
    After(4.6, ^{ dismiss(); });
}
// Intro chibi: bé mascot nhảy vào, tên bật lên từng chữ, bông hoa & tim bay
static void ShowIntro(void) {
    // Intro kính trắng trong suốt: lớp mờ phủ app, ngôi sao trắng xoay trong vòng viền sáng chạy, tên Painuzz
    UIWindow *w = KeyWindow(); if (!w || gIntro) return;
    IntroSound();
    CGFloat W2 = w.bounds.size.width, H2 = w.bounds.size.height;
    UIButton *v = [UIButton buttonWithType:UIButtonTypeCustom]; v.frame = w.bounds; v.clipsToBounds = YES; v.backgroundColor = [UIColor colorWithWhite:0 alpha:0.25];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; gIntro = v; v.alpha = 0; [w addSubview:v];
    UIVisualEffectView *bl = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]]; bl.frame = v.bounds; bl.userInteractionEnabled = NO; bl.alpha = 0.9; [v addSubview:bl];
    __block BOOL closing = NO;
    void (^dismiss)(void) = ^{
        if (closing) return; closing = YES; if (gIntroSnd) AudioServicesDisposeSystemSoundID(gIntroSnd), gIntroSnd = 0, gIntroSndInit = YES;
        [UIView animateWithDuration:0.45 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{ v.alpha = 0; v.transform = CGAffineTransformMakeScale(1.04, 1.04); } completion:^(BOOL f) { [v removeFromSuperview]; if (gIntro == v) gIntro = nil; }];
    };
    NDAdd(v, ^(UIAction *a) { dismiss(); });
    CGFloat D = 168, cy = H2 * 0.40;
    UIView *disc = [[UIView alloc] initWithFrame:CGRectMake((W2 - D) / 2, cy - D / 2, D, D)]; disc.layer.cornerRadius = D / 2; disc.backgroundColor = [UIColor colorWithWhite:1 alpha:0.05];
    disc.layer.borderWidth = 0.6; disc.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.18].CGColor; disc.alpha = 0; disc.transform = CGAffineTransformMakeScale(0.8, 0.8); [v addSubview:disc];
    RunRim(disc.layer, disc.bounds, D / 2, 1.8, 3.6, 0.85);
    RunRim(disc.layer, CGRectInset(disc.bounds, 14, 14), D / 2 - 14, 1.0, 5.2, 0.4);
    UIView *st = StarView(84, [UIColor colorWithWhite:1 alpha:0.9]); st.center = CGPointMake(D / 2, D / 2); [disc addSubview:st];
    NSString *name = NDNAME; NSDictionary *at = @{NSFontAttributeName: F(27, UIFontWeightHeavy), NSKernAttributeName: @3};
    CGFloat tw = [[[NSAttributedString alloc] initWithString:name attributes:at] size].width, lx = (W2 - tw) / 2; NSMutableArray *letters = [NSMutableArray array];
    for (NSUInteger i = 0; i < name.length; i++) {
        NSAttributedString *chr = [[NSAttributedString alloc] initWithString:[name substringWithRange:NSMakeRange(i, 1)] attributes:@{NSFontAttributeName: F(27, UIFontWeightHeavy), NSKernAttributeName: @4, NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.9]}]; CGSize cs = chr.size;
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(lx, cy + D / 2 + 26, cs.width + 2, cs.height)]; l.attributedText = chr; l.alpha = 0; l.transform = CGAffineTransformMakeTranslation(0, 14); [v addSubview:l]; [letters addObject:l]; lx += cs.width;
    }
    UILabel *sub = Lbl(@"Video Star tool", F(13, UIFontWeightMedium), [UIColor colorWithWhite:1 alpha:0.5], CGRectMake(0, cy + D / 2 + 74, W2, 18)); sub.textAlignment = NSTextAlignmentCenter; sub.alpha = 0; [v addSubview:sub];
    UILabel *hint = Lbl(@"chạm để vào", F(12, UIFontWeightSemibold), [UIColor colorWithWhite:1 alpha:0.4], CGRectMake(0, H2 - 56, W2, 16)); hint.textAlignment = NSTextAlignmentCenter; hint.alpha = 0; [v addSubview:hint];
    [UIView animateWithDuration:0.5 animations:^{ v.alpha = 1; } completion:nil];
    [UIView animateWithDuration:0.9 delay:0.15 usingSpringWithDamping:0.8 initialSpringVelocity:0.3 options:0 animations:^{ disc.alpha = 1; disc.transform = CGAffineTransformIdentity; } completion:nil];
    After(0.7, ^{
        if (closing) return;
        for (NSUInteger i = 0; i < letters.count; i++) { UILabel *l = letters[i]; [UIView animateWithDuration:0.5 delay:0.07 * i options:UIViewAnimationOptionCurveEaseOut animations:^{ l.alpha = 1; l.transform = CGAffineTransformIdentity; } completion:nil]; }
        [UIView animateWithDuration:0.6 delay:0.5 options:0 animations:^{ sub.alpha = 1; hint.alpha = 1; } completion:nil];
    });
    After(3.8, ^{ dismiss(); });
}


static void NDOpenURL(NSString *u) { NSURL *url = [NSURL URLWithString:u]; if (url) [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil]; }
static void ShowKawaiiIntro(void) {
    NDPanelOpen(@"Đã kích hoạt VideoStarTool", @"CODER BY NG HOANG MINH DUONG", ^NSArray *{
        return @[@{@"items": @[
            NDT(@"bubble.left.and.bubble.right.fill", @"Mở Zalo", @"Vào box chat", ^{ NDOpenURL(@"https://zalo.me/g/sezzef7briy3zfnao71z"); }),
            NDT(@"play.rectangle.fill", @"Mở TikTok", @"Xem kênh", ^{ NDOpenURL(@"https://www.tiktok.com/@painuzz?_r=1&_t=ZS-9BpO7jImROC"); })]}];
    });
    UIView *r = gPanel; After(8, ^{ if (gPanel && gPanel == r) NDPanelClose(nil); });
}

static void ShowUI(void) {
    UIWindow *w = KeyWindow();
    if (!w) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ ShowUI(); }); return; }
    SettingsLoad();
    [[NDUI shared] installIn:w];
    { static BOOL shown; if (!shown) { shown = YES; After(0.4, ^{ @try { ShowKawaiiIntro(); } @catch (NSException *e) { Log([NSString stringWithFormat:@"[intro] lỗi: %@", e]); } }); } }
    [NSTimer scheduledTimerWithTimeInterval:0.6 repeats:YES block:^(NSTimer *t) { if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return; @try { static int tk; BOOL bc = tk < 3; if (bc) Log([NSString stringWithFormat:@"[tick %d] fps", tk]); if (bc) Log(@"[tick] export"); ExportScan(); if (bc) Log(@"[tick] nút"); NativeScan(); if (bc) Log(@"[tick] xong"); tk++; } @catch (NSException *e) { Log([NSString stringWithFormat:@"[lỗi] timer: %@", e]); } }];
    [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *t) {
        NDUI *u = [NDUI shared];
        if (!gIntro && !gCover && u.overlay.hidden && u.fab.superview) [u.fab.superview bringSubviewToFront:u.fab];
    }];
}

static void SysInfo(void) {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    Log([NSString stringWithFormat:@"[sys] iOS %@ | %@ %@ (%@) | %@", UIDevice.currentDevice.systemVersion, info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"], info[@"CFBundleShortVersionString"], info[@"CFBundleVersion"], NSBundle.mainBundle.bundleIdentifier]);
}
static void InstallAll(int tryNo) {
    @try { InstallQRRecorder(); InstallSetupHook(); } @catch (NSException *e) { Log([NSString stringWithFormat:@"[hook] lỗi: %@", e]); }
    // class có thể nạp muộn: thử lại vài lần đến khi đủ hook
    BOOL ok = gSetupHooked && o_read && o_imp && o_start && o_new;
    if (!ok && tryNo < 12) After(0.5, ^{ InstallAll(tryNo + 1); });
}
static NSUncaughtExceptionHandler *gPrevEH;
static void NDExcHandler(NSException *e) {
    @try { NSString *l = [NSString stringWithFormat:@"[văng] %@: %@\n%@\n", e.name, e.reason, [e.callStackSymbols.firstObject description] ?: @""]; if (gLog) [gLog appendString:l]; [l writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:@"nd_lastcrash.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil]; } @catch (NSException *x) {}
    if (gPrevEH) gPrevEH(e);
}
static int gSigFD = -1;
static void NDSigHandler(int sig) {
    char b[64]; int n = snprintf(b, sizeof b, "\n[văng] tín hiệu %d\n", sig);
    if (gSigFD >= 0) { write(gSigFD, b, n); void *bt[48]; int c = backtrace(bt, 48); backtrace_symbols_fd(bt, c, gSigFD); fsync(gSigFD); }
    signal(sig, SIG_DFL); raise(sig);
}
static void NDInstallSignals(void) {
    @try { gSigFD = open([NDDocFile(@"ngduong_live.txt") fileSystemRepresentation], O_WRONLY | O_APPEND | O_CREAT, 0644);
        int sigs[] = {SIGSEGV, SIGABRT, SIGBUS, SIGILL, SIGFPE, SIGTRAP}; for (size_t i = 0; i < sizeof sigs / sizeof sigs[0]; i++) signal(sigs[i], NDSigHandler); } @catch (NSException *e) {}
}
static void NDCompat(void) {
    NSArray *chk = @[@[@"VideoReviewEditVC", @"seekToNextScene"], @[@"VideoReviewEditVC", @"seekToPreviousScene"], @[@"MultiLayerWizEffectVC", @"selectLayerNum:flash:"],
                     @[@"MultiLayerEngine", @"setupImage:layerNum:layerType:clearMask:"], @[@"MultiLayerEngine", @"setupVideoLayer:forLayer:withInitialVolume:multiCheck:"], @[@"MultiLayerLayer", @"is3DLayer"]];
    NSMutableArray *miss = [NSMutableArray array];
    for (NSArray *c in chk) { Class k = NSClassFromString(c[0]); if (!k) { [miss addObject:[c[0] stringByAppendingString:@" (không có class)"]]; continue; } if (![k instancesRespondToSelector:NSSelectorFromString(c[1])]) [miss addObject:[NSString stringWithFormat:@"%@.%@", c[0], c[1]]]; }
    Log([NSString stringWithFormat:@"[compat] %@", miss.count ? [@"thiếu: " stringByAppendingString:[miss componentsJoinedByString:@", "]] : @"đủ hàm cần thiết"]);
    if (miss.count) QuickToast(@"Bản Video Star này thiếu vài hàm, một số chức năng có thể không chạy. Gửi Nhật ký cho tác giả.");
}
__attribute__((constructor)) static void ndInit(void) {
    // chống văng lặp: nếu 2 lần mở liên tiếp app tắt trong vài giây đầu thì lần này chạy "an toàn" (không hook gì cả)
    @try { NSFileManager *fm = NSFileManager.defaultManager; NSString *lv = NDDocFile(@"ngduong_live.txt"), *pv = NDDocFile(@"ngduong_prev.txt");
        if ([fm fileExistsAtPath:lv]) { [fm removeItemAtPath:pv error:nil]; [fm moveItemAtPath:lv toPath:pv error:nil]; } } @catch (NSException *e) {}
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSInteger crashes = [d boolForKey:@"nd.pending"] ? [d integerForKey:@"nd.crash"] + 1 : 0;
    BOOL safe = crashes >= 2;
    [d setInteger:safe ? 0 : crashes forKey:@"nd.crash"]; [d setBool:!safe forKey:@"nd.pending"]; [d synchronize];
    gPrevEH = NSGetUncaughtExceptionHandler(); NSSetUncaughtExceptionHandler(&NDExcHandler);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 9 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [d setBool:NO forKey:@"nd.pending"]; [d setInteger:0 forKey:@"nd.crash"]; [d synchronize]; });
    if (safe) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ @try { QuickToast(@"Chế độ an toàn: tool tạm tắt vì app vừa văng 2 lần. Mở lại app để dùng bình thường."); } @catch (NSException *e) {} });
        return;
    }
    NDInstallSignals();
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { Log([NSString stringWithFormat:@"[mem] iOS cảnh báo bộ nhớ, còn %.0f MB", os_proc_available_memory() / 1048576.0]); }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ @try { NDCompat(); } @catch (NSException *e) {} });
    @try { SysInfo(); InstallAll(0); HistLoad(); } @catch (NSException *e) { Log([NSString stringWithFormat:@"[lỗi] hook sớm: %@", e]); }
    dispatch_async(dispatch_get_main_queue(), ^{ @try { ShowUI(); } @catch (NSException *e) { Log([NSString stringWithFormat:@"[lỗi] khởi động: %@", e]); } });
}