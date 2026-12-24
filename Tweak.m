// FBStyle: tweak giao diện CỤC BỘ cho app Facebook (iOS).
// Mọi thay đổi chỉ hiện trên máy bạn, không đổi dữ liệu tài khoản, người khác không thấy.
// Mở menu: giữ 3 ngón tay trên màn hình khoảng 1 giây.
//
// Dùng method swizzling thuần (objc runtime) nên không phụ thuộc Substrate/ElleKit,
// phù hợp để inject bằng Sideloadly / ESign / TrollStore.

#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>

#define RGB(h) [UIColor colorWithRed:(((h) >> 16) & 0xFF) / 255.0 green:(((h) >> 8) & 0xFF) / 255.0 blue:((h) & 0xFF) / 255.0 alpha:1.0]

#pragma mark - Prefs

static NSString *const kTheme    = @"fbs_theme";     // 0 hệ thống, 1 sáng, 2 tối
static NSString *const kNameOn   = @"fbs_name_on";
static NSString *const kRealName = @"fbs_real_name";
static NSString *const kFakeName = @"fbs_fake_name";
static NSString *const kFont     = @"fbs_font";      // PostScript name
static NSString *const kFrame    = @"fbs_frame";     // 0 tắt, 1..4 kiểu khung
static NSString *const kEffect   = @"fbs_effect";    // 0 không, 1 phát sáng, 2 gradient

static NSInteger gTheme, gFrame, gEffect;
static BOOL gNameOn;
static NSString *gReal = @"", *gFake = @"", *gFont = @"";
static NSMutableArray<NSString *> *gFonts;
static char kRingKey, kDecoKey, kGestureKey;

static NSString *const kRestartMsg = @"Đã lưu. Vuốt tắt Facebook rồi mở lại để áp dụng cho toàn bộ màn hình.";

static void FBSLoad(void) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    gTheme  = [d integerForKey:kTheme];
    gFrame  = [d integerForKey:kFrame];
    gEffect = [d integerForKey:kEffect];
    gNameOn = [d boolForKey:kNameOn];
    gReal   = [d stringForKey:kRealName] ?: @"";
    gFake   = [d stringForKey:kFakeName] ?: @"";
    gFont   = [d stringForKey:kFont] ?: @"";
}

static void FBSSet(NSString *k, id v) {
    [NSUserDefaults.standardUserDefaults setObject:v forKey:k];
    FBSLoad();
}

#pragma mark - Runtime helpers

static void FBSSwizzle(Class c, SEL orig, SEL repl) {
    Method m1 = class_getInstanceMethod(c, orig);
    Method m2 = class_getInstanceMethod(c, repl);
    if (!m1 || !m2) return;
    if (class_addMethod(c, orig, method_getImplementation(m2), method_getTypeEncoding(m2))) {
        class_replaceMethod(c, repl, method_getImplementation(m1), method_getTypeEncoding(m1));
    } else {
        method_exchangeImplementations(m1, m2);
    }
}

static NSArray<UIWindow *> *FBSWindows(void) {
    NSMutableArray *a = [NSMutableArray array];
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:UIWindowScene.class]) [a addObjectsFromArray:((UIWindowScene *)s).windows];
    }
    return a;
}

static UIViewController *FBSTopVC(void) {
    UIWindow *w = nil;
    for (UIWindow *x in FBSWindows()) { if (x.isKeyWindow) { w = x; break; } }
    if (!w) w = FBSWindows().firstObject;
    UIViewController *vc = w.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

#pragma mark - Tên ảo

static NSString *FBSReplace(NSString *s, BOOL *changed) {
    if (changed) *changed = NO;
    if (!gNameOn || s.length == 0 || gReal.length == 0 || gFake.length == 0) return s;
    if ([s rangeOfString:gReal].location == NSNotFound) return s;
    if (changed) *changed = YES;
    return [s stringByReplacingOccurrencesOfString:gReal withString:gFake];
}

#pragma mark - Phông chữ

static NSString *FBSFontDir(void) {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *d = [docs stringByAppendingPathComponent:@"FBStyleFonts"];
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}

static void FBSRegisterFontFile(NSString *path) {
    NSURL *u = [NSURL fileURLWithPath:path];
    CGDataProviderRef p = CGDataProviderCreateWithURL((__bridge CFURLRef)u);
    if (!p) return;
    CGFontRef f = CGFontCreateWithDataProvider(p);
    CGDataProviderRelease(p);
    if (!f) return;
    NSString *ps = (__bridge_transfer NSString *)CGFontCopyPostScriptName(f);
    CFErrorRef err = NULL;
    CTFontManagerRegisterGraphicsFont(f, &err);   // lỗi "đã đăng ký" có thể bỏ qua
    if (err) CFRelease(err);
    CGFontRelease(f);
    if (ps.length && ![gFonts containsObject:ps]) [gFonts addObject:ps];
}

static UIFont *FBSMapFont(UIFont *orig) {
    if (gFont.length == 0 || !orig) return orig;
    NSString *fn = orig.fontName;
    // Chỉ thay phông hệ thống, giữ nguyên phông icon / emoji.
    if (!([fn hasPrefix:@".SF"] || [fn hasPrefix:@"SFUI"] || [fn hasPrefix:@"SFPro"] || [fn hasPrefix:@"Helvetica"])) return orig;
    BOOL bold = (orig.fontDescriptor.symbolicTraits & UIFontDescriptorTraitBold) != 0;
    UIFont *f = nil;
    if (bold) {
        NSString *base = [gFont stringByReplacingOccurrencesOfString:@"-Regular" withString:@""];
        f = [UIFont fontWithName:[base stringByAppendingString:@"-Bold"] size:orig.pointSize];
    }
    if (!f) f = [UIFont fontWithName:gFont size:orig.pointSize];
    return f ?: orig;
}

static NSAttributedString *FBSMapAttrFonts(NSAttributedString *a) {
    if (gFont.length == 0 || a.length == 0) return a;
    NSMutableAttributedString *m = [a mutableCopy];
    [a enumerateAttribute:NSFontAttributeName inRange:NSMakeRange(0, a.length) options:0
               usingBlock:^(id v, NSRange r, BOOL *stop) {
        if ([v isKindOfClass:UIFont.class]) {
            UIFont *n = FBSMapFont(v);
            if (n != v) [m addAttribute:NSFontAttributeName value:n range:r];
        }
    }];
    return m;
}

#pragma mark - Hiệu ứng tên

static UIColor *FBSGradientColor(void) {
    static UIColor *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGSize sz = CGSizeMake(240, 8);
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz];
        UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            NSArray *cols = @[(id)RGB(0x5865F2).CGColor, (id)RGB(0xEB459E).CGColor, (id)RGB(0xFEE75C).CGColor];
            CGGradientRef g = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cols, NULL);
            CGContextDrawLinearGradient(ctx.CGContext, g, CGPointZero, CGPointMake(sz.width, 0), 0);
            CGGradientRelease(g);
            CGColorSpaceRelease(cs);
        }];
        c = [UIColor colorWithPatternImage:img];
    });
    return c;
}

@interface UILabel (FBS)
- (void)fbs_setText:(NSString *)t;
- (void)fbs_setAttributedText:(NSAttributedString *)t;
- (void)fbs_setFont:(UIFont *)f;
@end

static void FBSClearDeco(UILabel *l) {
    if (objc_getAssociatedObject(l, &kDecoKey)) {
        l.layer.shadowOpacity = 0;
        objc_setAssociatedObject(l, &kDecoKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void FBSDecorate(UILabel *l) {
    if (gEffect == 0) { FBSClearDeco(l); return; }
    objc_setAssociatedObject(l, &kDecoKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (gEffect == 1) {
        l.layer.shadowColor = RGB(0x5865F2).CGColor;
        l.layer.shadowRadius = 5;
        l.layer.shadowOpacity = 0.95;
        l.layer.shadowOffset = CGSizeZero;
        l.layer.masksToBounds = NO;
    } else if (gEffect == 2 && l.attributedText.length) {
        NSMutableAttributedString *m = [l.attributedText mutableCopy];
        [m addAttribute:NSForegroundColorAttributeName value:FBSGradientColor() range:NSMakeRange(0, m.length)];
        [l fbs_setAttributedText:m];   // sau swizzle, selector này gọi bản gốc
    }
}

@implementation UILabel (FBS)
- (void)fbs_setText:(NSString *)t {
    BOOL ch = NO;
    NSString *n = FBSReplace(t, &ch);
    [self fbs_setText:n];
    if (ch) FBSDecorate(self); else FBSClearDeco(self);
}
- (void)fbs_setAttributedText:(NSAttributedString *)t {
    t = FBSMapAttrFonts(t);
    if (t.length && gNameOn && gReal.length && gFake.length && [t.string containsString:gReal]) {
        NSMutableAttributedString *m = [t mutableCopy];
        [m.mutableString replaceOccurrencesOfString:gReal withString:gFake options:0 range:NSMakeRange(0, m.length)];
        [self fbs_setAttributedText:m];
        FBSDecorate(self);
    } else {
        [self fbs_setAttributedText:t];
        FBSClearDeco(self);
    }
}
- (void)fbs_setFont:(UIFont *)f {
    [self fbs_setFont:FBSMapFont(f)];
}
@end

@interface UIButton (FBS)
- (void)fbs_setTitle:(NSString *)t forState:(UIControlState)s;
@end
@implementation UIButton (FBS)
- (void)fbs_setTitle:(NSString *)t forState:(UIControlState)s {
    BOOL ch = NO;
    [self fbs_setTitle:FBSReplace(t, &ch) forState:s];
}
@end

#pragma mark - Khung avatar

static void FBSStyleRing(CAGradientLayer *ring, NSInteger style) {
    [ring removeAllAnimations];
    ring.type = kCAGradientLayerAxial;
    ring.startPoint = CGPointMake(0, 0);
    ring.endPoint = CGPointMake(1, 1);
    switch (style) {
        case 1:
            ring.colors = @[(id)RGB(0x5865F2).CGColor, (id)RGB(0xEB459E).CGColor];
            break;
        case 2:
            ring.type = kCAGradientLayerConic;
            ring.startPoint = CGPointMake(0.5, 0.5);
            ring.endPoint = CGPointMake(0.5, 0);
            ring.colors = @[(id)RGB(0xFF3B30).CGColor, (id)RGB(0xFFCC00).CGColor, (id)RGB(0x34C759).CGColor,
                            (id)RGB(0x00C7FF).CGColor, (id)RGB(0x5856D6).CGColor, (id)RGB(0xFF2D95).CGColor,
                            (id)RGB(0xFF3B30).CGColor];
            break;
        case 3:
            ring.colors = @[(id)RGB(0xF5C542).CGColor, (id)RGB(0xFFF1A8).CGColor, (id)RGB(0xB8860B).CGColor];
            break;
        default:
            ring.type = kCAGradientLayerConic;
            ring.startPoint = CGPointMake(0.5, 0.5);
            ring.endPoint = CGPointMake(0.5, 0);
            ring.colors = @[(id)RGB(0x00F0FF).CGColor, (id)RGB(0x9B5CFF).CGColor, (id)RGB(0xFF3CAC).CGColor,
                            (id)RGB(0x00F0FF).CGColor];
            break;
    }
}

static void FBSEnsureAnim(CAGradientLayer *ring, NSInteger style) {
    if ((style == 2 || style == 4) && ![ring animationForKey:@"spin"]) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        a.fromValue = @0;
        a.toValue = @(M_PI * 2);
        a.duration = 3.0;
        a.repeatCount = HUGE_VALF;
        a.removedOnCompletion = NO;
        [ring addAnimation:a forKey:@"spin"];
    } else if (style == 3 && ![ring animationForKey:@"pulse"]) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
        a.fromValue = @1.0;
        a.toValue = @0.4;
        a.duration = 1.0;
        a.autoreverses = YES;
        a.repeatCount = HUGE_VALF;
        a.removedOnCompletion = NO;
        [ring addAnimation:a forKey:@"pulse"];
    }
}

static void FBSUpdateRing(UIImageView *v) {
    CAGradientLayer *ring = objc_getAssociatedObject(v, &kRingKey);
    CGSize s = v.bounds.size;
    // Heuristic nhận diện avatar: ảnh vuông, nhỏ hơn 220pt, bo tròn hoàn toàn.
    BOOL want = gFrame > 0 && v.image != nil && s.width >= 24 && s.width <= 220
             && fabs(s.width - s.height) < 1.0 && v.layer.cornerRadius >= s.width / 2.0 - 1.0;
    if (!want) {
        if (ring) {
            [ring removeFromSuperlayer];
            objc_setAssociatedObject(v, &kRingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!ring) {
        ring = [CAGradientLayer layer];
        ring.mask = [CAShapeLayer layer];
        objc_setAssociatedObject(v, &kRingKey, ring, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (ring.superlayer != v.layer) [v.layer addSublayer:ring];
    NSString *tag = [NSString stringWithFormat:@"s%ld", (long)gFrame];
    if (![ring.name isEqualToString:tag]) {
        ring.name = tag;
        FBSStyleRing(ring, gFrame);
    }
    ring.bounds = CGRectMake(0, 0, s.width, s.height);
    ring.position = CGPointMake(s.width / 2.0, s.height / 2.0);
    CAShapeLayer *m = (CAShapeLayer *)ring.mask;
    CGFloat w = MAX(2.0, s.width * 0.06);
    UIBezierPath *p = [UIBezierPath bezierPathWithOvalInRect:ring.bounds];
    [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectInset(ring.bounds, w, w)]];
    m.fillRule = kCAFillRuleEvenOdd;
    m.frame = ring.bounds;
    m.path = p.CGPath;
    [CATransaction commit];
    FBSEnsureAnim(ring, gFrame);
}

@interface UIImageView (FBS)
- (void)fbs_layoutSubviews;
@end
@implementation UIImageView (FBS)
- (void)fbs_layoutSubviews {
    [self fbs_layoutSubviews];
    FBSUpdateRing(self);
}
@end

static void FBSWalk(UIView *v) {
    if ([v isKindOfClass:UIImageView.class]) [v setNeedsLayout];
    for (UIView *s in v.subviews) FBSWalk(s);
}
static void FBSRefreshAll(void) {
    for (UIWindow *w in FBSWindows()) FBSWalk(w);
}

#pragma mark - Chủ đề sáng / tối

static UIUserInterfaceStyle FBSStyle(void) {
    if (gTheme == 1) return UIUserInterfaceStyleLight;
    if (gTheme == 2) return UIUserInterfaceStyleDark;
    return UIUserInterfaceStyleUnspecified;
}

@interface UIView (FBS)
- (void)fbs_setOverrideUserInterfaceStyle:(UIUserInterfaceStyle)s;
@end
@implementation UIView (FBS)
- (void)fbs_setOverrideUserInterfaceStyle:(UIUserInterfaceStyle)s {
    [self fbs_setOverrideUserInterfaceStyle:(gTheme == 0 ? s : FBSStyle())];
}
@end

@interface UIViewController (FBS)
- (void)fbs_setOverrideUserInterfaceStyle:(UIUserInterfaceStyle)s;
@end
@implementation UIViewController (FBS)
- (void)fbs_setOverrideUserInterfaceStyle:(UIUserInterfaceStyle)s {
    [self fbs_setOverrideUserInterfaceStyle:(gTheme == 0 ? s : FBSStyle())];
}
@end

static void FBSApplyTheme(void) {
    for (UIWindow *w in FBSWindows()) [w fbs_setOverrideUserInterfaceStyle:FBSStyle()];
}

#pragma mark - Menu

static void FBSMenu(void);

static void FBSAfter(void (^b)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), b);
}
static UIAlertAction *FBSAct(NSString *title, void (^h)(void)) {
    return [UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        if (h) FBSAfter(h);
    }];
}
static UIAlertAction *FBSCancel(NSString *t) {
    return [UIAlertAction actionWithTitle:t style:UIAlertActionStyleCancel handler:nil];
}
static void FBSShow(UIAlertController *ac) {
    [FBSTopVC() presentViewController:ac animated:YES completion:nil];
}
static void FBSInfo(NSString *m) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"FB Style" message:m preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:FBSCancel(@"OK")];
        FBSShow(ac);
    });
}
static NSString *FBSMark(BOOL on, NSString *t) {
    return on ? [@"✓ " stringByAppendingString:t] : t;
}

static void FBSThemeMenu(void) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Chủ đề" message:@"Trong Facebook, đặt Chế độ tối = \"Dùng cài đặt hệ thống\" để chủ đề này có tác dụng." preferredStyle:UIAlertControllerStyleAlert];
    NSArray *names = @[@"Theo hệ thống", @"Sáng (trắng)", @"Tối (đen)"];
    for (NSInteger i = 0; i < 3; i++) {
        [ac addAction:FBSAct(FBSMark(gTheme == i, names[i]), ^{
            FBSSet(kTheme, @(i));
            FBSApplyTheme();
        })];
    }
    [ac addAction:FBSCancel(@"Đóng")];
    FBSShow(ac);
}

static void FBSNameMenu(void) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Tên ảo" message:@"Chỉ đổi cách hiển thị trên máy bạn. Nhập tên thật đầy đủ như đang hiện trên Facebook để tránh thay nhầm chữ khác." preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"Tên thật (đang hiện trên FB)"; tf.text = gReal; }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"Tên ảo muốn hiện"; tf.text = gFake; }];
    __weak UIAlertController *w = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"Lưu và bật" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSString *r = [w.textFields[0].text stringByTrimmingCharactersInSet:ws] ?: @"";
        NSString *f = [w.textFields[1].text stringByTrimmingCharactersInSet:ws] ?: @"";
        FBSSet(kRealName, r);
        FBSSet(kFakeName, f);
        FBSSet(kNameOn, @(r.length > 0 && f.length > 0));
        FBSAfter(^{ FBSInfo(kRestartMsg); });
    }]];
    [ac addAction:FBSAct(@"Tắt tên ảo", ^{ FBSSet(kNameOn, @NO); FBSInfo(kRestartMsg); })];
    [ac addAction:FBSCancel(@"Đóng")];
    FBSShow(ac);
}

static void FBSDownloadFont(NSString *s) {
    NSURL *u = [NSURL URLWithString:s];
    NSString *ext = u.pathExtension.lowercaseString;
    if (![u.scheme isEqualToString:@"https"] || !([ext isEqualToString:@"ttf"] || [ext isEqualToString:@"otf"])) {
        FBSInfo(@"Cần link https trỏ thẳng tới file .ttf hoặc .otf.");
        return;
    }
    [[NSURLSession.sharedSession downloadTaskWithURL:u completionHandler:^(NSURL *loc, NSURLResponse *resp, NSError *err) {
        if (!loc || err) { FBSInfo(@"Tải phông thất bại."); return; }
        NSString *dest = [FBSFontDir() stringByAppendingPathComponent:[NSString stringWithFormat:@"font-%u.%@", arc4random(), ext]];
        NSError *mv = nil;
        [NSFileManager.defaultManager moveItemAtURL:loc toURL:[NSURL fileURLWithPath:dest] error:&mv];
        if (mv) { FBSInfo(@"Không lưu được file phông."); return; }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSUInteger before = gFonts.count;
            FBSRegisterFontFile(dest);
            if (gFonts.count == before) {
                [NSFileManager.defaultManager removeItemAtPath:dest error:nil];
                FBSInfo(@"File không phải phông hợp lệ hoặc đã có sẵn.");
            } else {
                FBSInfo([NSString stringWithFormat:@"Đã thêm phông %@. Mở menu Phông chữ để chọn.", gFonts.lastObject]);
            }
        });
    }] resume];
}

static void FBSFontMenu(void) {
    NSString *msg = gFonts.count ? nil : @"Chưa có phông nào. Chọn \"Tải từ link\" để thêm file .ttf hoặc .otf.";
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Phông chữ" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:FBSAct(FBSMark(gFont.length == 0, @"Mặc định"), ^{ FBSSet(kFont, @""); FBSInfo(kRestartMsg); })];
    for (NSString *ps in [gFonts copy]) {
        [ac addAction:FBSAct(FBSMark([gFont isEqualToString:ps], ps), ^{ FBSSet(kFont, ps); FBSInfo(kRestartMsg); })];
    }
    [ac addAction:FBSAct(@"Tải từ link…", ^{
        UIAlertController *in = [UIAlertController alertControllerWithTitle:@"Tải phông" message:@"Dán link https trực tiếp tới file .ttf / .otf" preferredStyle:UIAlertControllerStyleAlert];
        [in addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"https://…/font.ttf"; tf.keyboardType = UIKeyboardTypeURL; tf.autocapitalizationType = UITextAutocapitalizationTypeNone; }];
        __weak UIAlertController *w = in;
        [in addAction:[UIAlertAction actionWithTitle:@"Tải" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSString *s = [w.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
            FBSDownloadFont(s);
        }]];
        [in addAction:FBSCancel(@"Huỷ")];
        FBSShow(in);
    })];
    [ac addAction:FBSCancel(@"Đóng")];
    FBSShow(ac);
}

static void FBSFrameMenu(void) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Khung avatar" message:@"Tự nhận diện ảnh đại diện tròn. Có thể bỏ sót ở vài màn hình." preferredStyle:UIAlertControllerStyleAlert];
    NSArray *names = @[@"Tắt", @"Blurple → hồng", @"Cầu vồng xoay", @"Vàng nhấp nháy", @"Neon xoay"];
    for (NSInteger i = 0; i < (NSInteger)names.count; i++) {
        [ac addAction:FBSAct(FBSMark(gFrame == i, names[i]), ^{
            FBSSet(kFrame, @(i));
            FBSRefreshAll();
        })];
    }
    [ac addAction:FBSCancel(@"Đóng")];
    FBSShow(ac);
}

static void FBSEffectMenu(void) {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Hiệu ứng tên ảo" message:@"Chỉ áp dụng cho chữ đã được đổi thành tên ảo." preferredStyle:UIAlertControllerStyleAlert];
    NSArray *names = @[@"Không", @"Phát sáng", @"Chữ gradient"];
    for (NSInteger i = 0; i < 3; i++) {
        [ac addAction:FBSAct(FBSMark(gEffect == i, names[i]), ^{
            FBSSet(kEffect, @(i));
            FBSInfo(kRestartMsg);
        })];
    }
    [ac addAction:FBSCancel(@"Đóng")];
    FBSShow(ac);
}

static void FBSMenu(void) {
    if ([FBSTopVC() isKindOfClass:UIAlertController.class]) return;
    NSArray *themes = @[@"Hệ thống", @"Sáng", @"Tối"];
    NSString *msg = [NSString stringWithFormat:@"Chủ đề: %@\nTên ảo: %@\nPhông: %@",
                     themes[MAX(0, MIN(2, gTheme))],
                     (gNameOn && gFake.length) ? gFake : @"tắt",
                     gFont.length ? gFont : @"mặc định"];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"FB Style" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:FBSAct(@"Chủ đề sáng / tối", ^{ FBSThemeMenu(); })];
    [ac addAction:FBSAct(@"Tên ảo", ^{ FBSNameMenu(); })];
    [ac addAction:FBSAct(@"Phông chữ", ^{ FBSFontMenu(); })];
    [ac addAction:FBSAct(@"Khung avatar", ^{ FBSFrameMenu(); })];
    [ac addAction:FBSAct(@"Hiệu ứng tên", ^{ FBSEffectMenu(); })];
    [ac addAction:FBSCancel(@"Đóng")];
    FBSShow(ac);
}

#pragma mark - Gesture mở menu + áp chủ đề khi có window

@interface FBSHandler : NSObject
@end
@implementation FBSHandler
+ (void)press:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) FBSMenu();
}
@end

@interface UIWindow (FBS)
- (void)fbs_becomeKeyWindow;
@end
@implementation UIWindow (FBS)
- (void)fbs_becomeKeyWindow {
    [self fbs_becomeKeyWindow];
    if (gTheme != 0) [self fbs_setOverrideUserInterfaceStyle:FBSStyle()];
    if (!objc_getAssociatedObject(self, &kGestureKey)) {
        UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:FBSHandler.class action:@selector(press:)];
        g.numberOfTouchesRequired = 3;
        g.minimumPressDuration = 1.0;
        g.cancelsTouchesInView = NO;
        [self addGestureRecognizer:g];
        objc_setAssociatedObject(self, &kGestureKey, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
@end

#pragma mark - Init

__attribute__((constructor))
static void FBSInit(void) {
    @autoreleasepool {
        gFonts = [NSMutableArray array];
        FBSLoad();

        NSString *dir = FBSFontDir();
        for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
            NSString *e = f.pathExtension.lowercaseString;
            if ([e isEqualToString:@"ttf"] || [e isEqualToString:@"otf"]) {
                FBSRegisterFontFile([dir stringByAppendingPathComponent:f]);
            }
        }

        FBSSwizzle(UILabel.class, @selector(setText:), @selector(fbs_setText:));
        FBSSwizzle(UILabel.class, @selector(setAttributedText:), @selector(fbs_setAttributedText:));
        FBSSwizzle(UILabel.class, @selector(setFont:), @selector(fbs_setFont:));
        FBSSwizzle(UIButton.class, @selector(setTitle:forState:), @selector(fbs_setTitle:forState:));
        FBSSwizzle(UIImageView.class, @selector(layoutSubviews), @selector(fbs_layoutSubviews));
        FBSSwizzle(UIWindow.class, @selector(becomeKeyWindow), @selector(fbs_becomeKeyWindow));
        FBSSwizzle(UIView.class, @selector(setOverrideUserInterfaceStyle:), @selector(fbs_setOverrideUserInterfaceStyle:));
        FBSSwizzle(UIViewController.class, @selector(setOverrideUserInterfaceStyle:), @selector(fbs_setOverrideUserInterfaceStyle:));
    }
}
