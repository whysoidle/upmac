#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <UserNotifications/UserNotifications.h>
#include "macos_ui.h"

#ifndef UPMAC_VERSION
#define UPMAC_VERSION "0.3.0"
#endif
#ifndef UPMAC_BUILD
#define UPMAC_BUILD "9"
#endif

static NSString *StrOrEmpty(const char *s) {
    if (!s) return @"";
    NSString *ns = [NSString stringWithUTF8String:s];
    return ns ?: @"";
}

static NSString *StrOrNil(const char *s) {
    if (!s || s[0] == '\0') return nil;
    return [NSString stringWithUTF8String:s];
}

static BOOL IsDarkAppearance(NSAppearance *appearance) {
    NSAppearanceName best = [appearance bestMatchFromAppearancesWithNames:@[
        NSAppearanceNameAqua,
        NSAppearanceNameDarkAqua
    ]];
    return [best isEqualToString:NSAppearanceNameDarkAqua];
}

static BOOL ReducedMotionEnabled(void) {
    return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceMotion];
}

static BOOL ReducedTransparencyEnabled(void) {
    return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldReduceTransparency];
}

static BOOL IncreasedContrastEnabled(void) {
    return [[NSWorkspace sharedWorkspace] accessibilityDisplayShouldIncreaseContrast];
}

static NSString *SourceLabel(uint32_t src) {
    switch (src) {
        case UPMAC_SOURCE_SPARKLE:    return @"Sparkle";
        case UPMAC_SOURCE_BREW_LOCAL: return @"Brew";
        case UPMAC_SOURCE_BREW_CASK:  return @"Cask";
        case UPMAC_SOURCE_GITHUB:     return @"GitHub";
        default:                      return @"";
    }
}

static NSColor *SourceColor(uint32_t src) {
    switch (src) {
        case UPMAC_SOURCE_SPARKLE:    return [NSColor systemPurpleColor];
        case UPMAC_SOURCE_BREW_LOCAL: return [NSColor systemOrangeColor];
        case UPMAC_SOURCE_BREW_CASK:  return [NSColor systemTealColor];
        case UPMAC_SOURCE_GITHUB:     return [NSColor systemIndigoColor];
        default:                      return [NSColor secondaryLabelColor];
    }
}

static NSString *KindSubtitle(uint32_t kind) {
    switch (kind) {
        case UPMAC_KIND_BREW_UPGRADE:   return @"Через Homebrew";
        case UPMAC_KIND_DIRECT_ARCHIVE: return @"Автообновление (.app)";
        case UPMAC_KIND_PKG_INSTALLER:  return @"Установщик .pkg";
        case UPMAC_KIND_EXTERNAL_PAGE:  return @"Страница загрузки";
        default:                        return @"";
    }
}

#pragma mark - Level 0 · Apple Liquid Glass Backdrop

@interface UpGlassBackdropView : NSVisualEffectView
@end

@implementation UpGlassBackdropView

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSRect b = self.bounds;
    if (ReducedTransparencyEnabled()) {
        [[NSColor windowBackgroundColor] setFill];
        NSRectFill(b);
        return;
    }
    BOOL dark = IsDarkAppearance(self.effectiveAppearance);

    NSColor *topColor = dark
        ? [NSColor colorWithSRGBRed:0.11 green:0.13 blue:0.18 alpha:0.22]
        : [NSColor colorWithSRGBRed:0.90 green:0.94 blue:0.99 alpha:0.26];
    NSColor *midColor = dark
        ? [NSColor colorWithSRGBRed:0.08 green:0.09 blue:0.12 alpha:0.16]
        : [NSColor colorWithSRGBRed:0.97 green:0.98 blue:0.99 alpha:0.20];
    NSColor *botColor = dark
        ? [NSColor colorWithSRGBRed:0.07 green:0.08 blue:0.10 alpha:0.20]
        : [NSColor colorWithSRGBRed:0.94 green:0.96 blue:0.99 alpha:0.24];

    NSGradient *grad = [[NSGradient alloc] initWithColors:@[topColor, midColor, botColor]];
    [grad drawInRect:b angle:-90.0];
}

@end

#pragma mark - Level 1 · Apple Liquid Glass Card View

@interface UpGlassCardView : NSView
@property (nonatomic) CGFloat cornerRadius;
@property (nonatomic, strong, nullable) NSColor *tintColor;
@property (nonatomic) BOOL elevated;
@property (nonatomic) BOOL contentLayerSurface; /* Apple HIG Two-Layer Model: calm solid/semantic surface for content lists */
- (void)updateShadow;
@end

@implementation UpGlassCardView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _cornerRadius = 16.0;
        _elevated = YES;
        _contentLayerSurface = NO;
        self.wantsLayer = YES;
        self.layer.masksToBounds = NO;
    }
    return self;
}

- (void)setTintColor:(NSColor *)tintColor {
    _tintColor = tintColor;
    [self setNeedsDisplay:YES];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self updateShadow];
    [self setNeedsDisplay:YES];
}

- (void)layout {
    [super layout];
    [self updateShadow];
}

- (void)updateShadow {
    BOOL dark = IsDarkAppearance(self.effectiveAppearance);
    // Apple HIG: In Dark Mode, use layered luminance rather than heavy drop shadows.
    if (!self.elevated || self.contentLayerSurface || dark || ReducedTransparencyEnabled()) {
        self.layer.shadowOpacity = 0.0;
        return;
    }
    self.layer.shadowColor = [[NSColor blackColor] CGColor];
    self.layer.shadowOpacity = 0.055f;
    self.layer.shadowOffset = CGSizeMake(0, -1.5);
    self.layer.shadowRadius = 6.0;
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect rect = NSInsetRect(self.bounds, 0.5, 0.5);
    if (rect.size.width <= 2 || rect.size.height <= 2) return;

    BOOL dark = IsDarkAppearance(self.effectiveAppearance);
    BOOL reduceTrans = ReducedTransparencyEnabled();
    BOOL highContrast = IncreasedContrastEnabled();
    CGFloat r = MIN(self.cornerRadius, MIN(rect.size.width, rect.size.height) * 0.5);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:r yRadius:r];

    [NSGraphicsContext saveGraphicsState];
    [path addClip];

    if (self.contentLayerSurface || reduceTrans) {
        // Apple HIG Content Layer / Reduce Transparency: clean high-contrast semantic surface
        NSColor *fill = dark
            ? [NSColor colorWithSRGBRed:0.15 green:0.16 blue:0.19 alpha:(reduceTrans ? 1.0 : 0.84)]
            : [NSColor colorWithSRGBRed:1.00 green:1.00 blue:1.00 alpha:(reduceTrans ? 1.0 : 0.90)];
        [fill setFill];
        [path fill];
    } else {
        // Apple HIG Functional Layer: subtle neutral Liquid Glass (never washing out label contrast!)
        NSColor *topFill = dark
            ? [NSColor colorWithSRGBRed:0.22 green:0.23 blue:0.27 alpha:0.74]
            : [NSColor colorWithSRGBRed:1.00 green:1.00 blue:1.00 alpha:0.84];
        NSColor *botFill = dark
            ? [NSColor colorWithSRGBRed:0.17 green:0.18 blue:0.21 alpha:0.66]
            : [NSColor colorWithSRGBRed:0.96 green:0.97 blue:0.99 alpha:0.72];
        [[[NSGradient alloc] initWithStartingColor:topFill endingColor:botFill] drawInRect:rect angle:-90.0];

        // Very subtle top specular edge
        NSRect hiRect = NSMakeRect(rect.origin.x, NSMaxY(rect) - 1.0, rect.size.width, 1.0);
        NSColor *hiColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.15]
            : [NSColor colorWithWhite:1.0 alpha:0.92];
        [hiColor setFill];
        NSRectFillUsingOperation(hiRect, NSCompositingOperationSourceOver);
    }

    [NSGraphicsContext restoreGraphicsState];

    NSColor *strokeColor;
    if (self.tintColor) {
        strokeColor = [self.tintColor colorWithAlphaComponent:(highContrast ? 0.85 : (dark ? 0.55 : 0.45))];
    } else if (highContrast) {
        strokeColor = [NSColor separatorColor];
    } else {
        strokeColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.13]
            : [NSColor colorWithWhite:0.0 alpha:0.09];
    }
    [strokeColor setStroke];
    path.lineWidth = highContrast ? 1.0 : 0.75;
    [path stroke];
}

@end

#pragma mark - Level 2 · Centered Liquid Glass Pill View

@interface UpGlassPillView : NSView
@property (nonatomic, strong) NSView *dotView;
@property (nonatomic, strong) NSTextField *label;
@property (nonatomic, strong) NSColor *tintColor;
@property (nonatomic) BOOL showsDot;
@property (nonatomic, strong) NSLayoutConstraint *labelLeadingNoDot;
@property (nonatomic, strong) NSLayoutConstraint *labelLeadingWithDot;
- (instancetype)initWithHeight:(CGFloat)height fontSize:(CGFloat)fontSize;
- (void)configureWithText:(NSString *)text tint:(NSColor *)tint showDot:(BOOL)showDot;
@end

@implementation UpGlassPillView

- (instancetype)initWithHeight:(CGFloat)height fontSize:(CGFloat)fontSize {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;

    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;

    self.dotView = [[NSView alloc] initWithFrame:NSZeroRect];
    self.dotView.translatesAutoresizingMaskIntoConstraints = NO;
    self.dotView.wantsLayer = YES;
    self.dotView.layer.cornerRadius = 3.0;
    self.dotView.hidden = YES;
    [self addSubview:self.dotView];

    self.label = [NSTextField labelWithString:@""];
    self.label.translatesAutoresizingMaskIntoConstraints = NO;
    self.label.font = [NSFont monospacedDigitSystemFontOfSize:fontSize weight:NSFontWeightSemibold];
    self.label.alignment = NSTextAlignmentCenter;
    self.label.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.label setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.label setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addSubview:self.label];

    self.labelLeadingNoDot = [self.label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:9.5];
    self.labelLeadingWithDot = [self.label.leadingAnchor constraintEqualToAnchor:self.dotView.trailingAnchor constant:6.0];

    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintEqualToConstant:height],

        [self.dotView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:9.0],
        [self.dotView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.dotView.widthAnchor constraintEqualToConstant:6.0],
        [self.dotView.heightAnchor constraintEqualToConstant:6.0],

        self.labelLeadingNoDot,
        [self.label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-9.5],
        [self.label.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:-0.5],
    ]];

    return self;
}

- (void)configureWithText:(NSString *)text tint:(NSColor *)tint showDot:(BOOL)showDot {
    self.tintColor = tint ?: [NSColor secondaryLabelColor];
    self.showsDot = showDot;
    self.label.stringValue = text ?: @"";
    // Apple HIG Contrast Rule: NEVER draw same-hue colored text on a same-hue tinted pill.
    // Always use primary high-contrast `labelColor` paired with a vivid semantic status dot.
    self.label.textColor = [NSColor labelColor];
    self.dotView.hidden = !showDot;
    self.dotView.layer.backgroundColor = [self.tintColor CGColor];

    self.labelLeadingNoDot.active = !showDot;
    self.labelLeadingWithDot.active = showDot;
    [self setNeedsDisplay:YES];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    if (self.tintColor) {
        self.dotView.layer.backgroundColor = [self.tintColor CGColor];
    }
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect rect = NSInsetRect(self.bounds, 0.5, 0.5);
    if (rect.size.width <= 2 || rect.size.height <= 2) return;

    BOOL dark = IsDarkAppearance(self.effectiveAppearance);
    BOOL reduceTrans = ReducedTransparencyEnabled();
    BOOL highContrast = IncreasedContrastEnabled();
    CGFloat r = rect.size.height * 0.5;
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:r yRadius:r];

    [NSGraphicsContext saveGraphicsState];
    [path addClip];

    if (reduceTrans) {
        [(dark ? [NSColor colorWithWhite:0.24 alpha:1.0] : [NSColor colorWithWhite:0.93 alpha:1.0]) setFill];
        [path fill];
    } else {
        // Calm neutral glass pill surface guarantees WCAG AA+ (>7:1) contrast for labelColor text
        NSColor *topC = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.13]
            : [NSColor colorWithWhite:1.0 alpha:0.78];
        NSColor *botC = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.07]
            : [NSColor colorWithSRGBRed:0.93 green:0.95 blue:0.98 alpha:0.65];
        [[[NSGradient alloc] initWithStartingColor:topC endingColor:botC] drawInRect:rect angle:-90.0];

        NSColor *hi = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.16]
            : [NSColor colorWithWhite:1.0 alpha:0.85];
        [hi setFill];
        NSRectFillUsingOperation(NSMakeRect(rect.origin.x, NSMaxY(rect) - 1.0, rect.size.width, 1.0), NSCompositingOperationSourceOver);
    }

    [NSGraphicsContext restoreGraphicsState];

    NSColor *border = highContrast
        ? [NSColor separatorColor]
        : (dark
            ? [NSColor colorWithWhite:1.0 alpha:0.16]
            : [NSColor colorWithWhite:0.0 alpha:0.11]);
    [border setStroke];
    path.lineWidth = highContrast ? 1.0 : 0.75;
    [path stroke];
}

@end

#pragma mark - Level 2 · Liquid Glass Button (Primary / Secondary / Icon)

typedef NS_ENUM(NSInteger, UpGlassButtonStyle) {
    UpGlassButtonStyleSecondary = 0,
    UpGlassButtonStylePrimary = 1,
    UpGlassButtonStyleIcon = 2,
};

@interface UpGlassButton : NSButton
@property (nonatomic) UpGlassButtonStyle glassStyle;
@property (nonatomic) CGFloat glassCornerRadius;
@property (nonatomic) BOOL hovered;
@property (nonatomic, strong) NSTrackingArea *hoverArea;
+ (instancetype)buttonWithTitle:(NSString *)title
                     symbolName:(nullable NSString *)symbol
                          style:(UpGlassButtonStyle)style
                         target:(nullable id)target
                         action:(nullable SEL)action;
@end

@implementation UpGlassButton

+ (instancetype)buttonWithTitle:(NSString *)title
                     symbolName:(nullable NSString *)symbol
                          style:(UpGlassButtonStyle)style
                         target:(nullable id)target
                         action:(nullable SEL)action {
    UpGlassButton *btn = [[UpGlassButton alloc] initWithFrame:NSZeroRect];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    btn.bordered = NO;
    btn.bezelStyle = NSBezelStyleRegularSquare;
    btn.focusRingType = NSFocusRingTypeExterior;
    btn.glassStyle = style;
    btn.glassCornerRadius = (style == UpGlassButtonStyleIcon) ? 9.0 : 9.5;
    btn.target = target;
    btn.action = action;
    btn.title = title ?: @"";
    btn.font = [NSFont monospacedDigitSystemFontOfSize:12.0 weight:(style == UpGlassButtonStylePrimary ? NSFontWeightSemibold : NSFontWeightMedium)];
    if (symbol.length > 0) {
        NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:(title.length > 0 ? title : symbol)];
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:(style == UpGlassButtonStyleIcon ? 13.0 : 12.0)
                                                                                          weight:NSFontWeightMedium];
        btn.image = [img imageWithSymbolConfiguration:cfg];
        btn.imagePosition = (title.length > 0) ? NSImageLeading : NSImageOnly;
        btn.imageHugsTitle = YES;
    }
    btn.wantsLayer = YES;
    [btn updateTitleColors];
    return btn;
}

- (void)setGlassStyle:(UpGlassButtonStyle)glassStyle {
    _glassStyle = glassStyle;
    [self updateTitleColors];
    [self setNeedsDisplay:YES];
}

- (void)setTitle:(NSString *)title {
    [super setTitle:title];
    [self updateTitleColors];
}

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    if (!enabled) self.hovered = NO;
    [self updateTitleColors];
    [self setNeedsDisplay:YES];
}

- (void)setHidden:(BOOL)hidden {
    [super setHidden:hidden];
    if (hidden) self.hovered = NO;
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self updateTitleColors];
    [self setNeedsDisplay:YES];
}

- (void)updateTitleColors {
    NSColor *fg;
    if (self.glassStyle == UpGlassButtonStylePrimary) {
        fg = self.enabled ? [NSColor whiteColor] : [NSColor colorWithWhite:1.0 alpha:0.60];
    } else {
        fg = self.enabled ? [NSColor labelColor] : [NSColor tertiaryLabelColor];
    }
    self.contentTintColor = fg;
    if (self.title.length > 0) {
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.alignment = NSTextAlignmentCenter;
        ps.lineBreakMode = NSLineBreakByTruncatingTail;
        self.attributedTitle = [[NSAttributedString alloc] initWithString:self.title attributes:@{
            NSFontAttributeName: self.font ?: [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: fg,
            NSParagraphStyleAttributeName: ps,
        }];
    }
}

- (NSSize)intrinsicContentSize {
    if (self.glassStyle == UpGlassButtonStyleIcon) {
        return NSMakeSize(30.0, 28.0);
    }
    NSSize s = [super intrinsicContentSize];
    CGFloat extraW = (self.image != nil && self.title.length > 0) ? 24.0 : 20.0;
    return NSMakeSize(MAX(s.width + extraW, 64.0), 28.0);
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverArea) [self removeTrackingArea:self.hoverArea];
    self.hoverArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                  options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect)
                                                    owner:self
                                                 userInfo:nil];
    [self addTrackingArea:self.hoverArea];
}

- (void)mouseEntered:(NSEvent *)event {
    self.hovered = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event {
    self.hovered = NO;
    [self setNeedsDisplay:YES];
}

- (void)drawFocusRingMask {
    NSRect rect = NSInsetRect(self.bounds, 1.0, 1.0);
    [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:self.glassCornerRadius yRadius:self.glassCornerRadius] fill];
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect rect = NSInsetRect(self.bounds, 0.5, 0.5);
    if (rect.size.width <= 2 || rect.size.height <= 2) return;

    BOOL dark = IsDarkAppearance(self.effectiveAppearance);
    BOOL pressed = self.cell.isHighlighted && self.enabled;
    CGFloat r = MIN(self.glassCornerRadius, rect.size.height * 0.5);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:r yRadius:r];

    [NSGraphicsContext saveGraphicsState];
    [path addClip];

    if (self.glassStyle == UpGlassButtonStylePrimary) {
        CGFloat alpha = self.enabled ? 1.0 : 0.42;
        NSColor *topC = pressed
            ? [NSColor colorWithSRGBRed:0.06 green:0.42 blue:0.88 alpha:alpha]
            : (self.hovered
                ? [NSColor colorWithSRGBRed:0.20 green:0.62 blue:1.00 alpha:alpha]
                : [NSColor colorWithSRGBRed:0.13 green:0.55 blue:0.99 alpha:alpha]);
        NSColor *botC = pressed
            ? [NSColor colorWithSRGBRed:0.03 green:0.32 blue:0.78 alpha:alpha]
            : (self.hovered
                ? [NSColor colorWithSRGBRed:0.06 green:0.44 blue:0.94 alpha:alpha]
                : [NSColor colorWithSRGBRed:0.03 green:0.39 blue:0.90 alpha:alpha]);
        [[[NSGradient alloc] initWithStartingColor:topC endingColor:botC] drawInRect:rect angle:-90.0];

        // Top specular edge
        [[NSColor colorWithWhite:1.0 alpha:(self.enabled ? 0.34 : 0.14)] setFill];
        NSRectFillUsingOperation(NSMakeRect(rect.origin.x, NSMaxY(rect) - 1.0, rect.size.width, 1.0), NSCompositingOperationSourceOver);
    } else {
        CGFloat boost = pressed ? 0.08 : (self.hovered ? 0.06 : 0.0);
        NSColor *topC = dark
            ? [NSColor colorWithWhite:1.0 alpha:(self.enabled ? (0.14 + boost) : 0.06)]
            : [NSColor colorWithWhite:1.0 alpha:(self.enabled ? MIN(0.96, 0.80 + boost) : 0.45)];
        NSColor *botC = dark
            ? [NSColor colorWithWhite:1.0 alpha:(self.enabled ? (0.07 + boost * 0.6) : 0.03)]
            : [NSColor colorWithSRGBRed:0.94 green:0.96 blue:0.99 alpha:(self.enabled ? (0.62 + boost) : 0.34)];
        [[[NSGradient alloc] initWithStartingColor:topC endingColor:botC] drawInRect:rect angle:-90.0];

        [[NSColor colorWithWhite:1.0 alpha:(dark ? 0.18 : 0.90)] setFill];
        NSRectFillUsingOperation(NSMakeRect(rect.origin.x, NSMaxY(rect) - 1.0, rect.size.width, 1.0), NSCompositingOperationSourceOver);
    }

    [NSGraphicsContext restoreGraphicsState];

    NSColor *border = (self.glassStyle == UpGlassButtonStylePrimary)
        ? [NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.22 : 0.12)]
        : (dark
            ? [NSColor colorWithWhite:1.0 alpha:(self.hovered ? 0.24 : 0.15)]
            : [NSColor colorWithWhite:0.0 alpha:(self.hovered ? 0.15 : 0.10)]);
    [border setStroke];
    path.lineWidth = 0.75;
    [path stroke];

    [super drawRect:dirtyRect];
}

@end

#pragma mark - Level 2 · Liquid Glass Icon Well

@interface UpGlassIconWell : NSView
@property (nonatomic, strong) NSColor *tintColor;
@property (nonatomic, strong) NSImageView *symbolView;
@property (nonatomic) CGFloat boxSize;
@property (nonatomic) CGFloat wellRadius;
- (instancetype)initWithSymbol:(NSString *)symbol tint:(NSColor *)tint size:(CGFloat)size radius:(CGFloat)radius symbolPointSize:(CGFloat)pt;
- (void)updateSymbol:(NSString *)symbol tint:(NSColor *)tint;
@end

@implementation UpGlassIconWell

- (instancetype)initWithSymbol:(NSString *)symbol tint:(NSColor *)tint size:(CGFloat)size radius:(CGFloat)radius symbolPointSize:(CGFloat)pt {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _tintColor = tint;
    _boxSize = size;
    _wellRadius = radius;

    self.symbolView = [[NSImageView alloc] initWithFrame:NSZeroRect];
    self.symbolView.translatesAutoresizingMaskIntoConstraints = NO;
    NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:symbol];
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:pt weight:NSFontWeightSemibold];
    self.symbolView.image = [img imageWithSymbolConfiguration:cfg];
    self.symbolView.contentTintColor = tint;
    [self addSubview:self.symbolView];

    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintEqualToConstant:size],
        [self.heightAnchor constraintEqualToConstant:size],
        [self.symbolView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [self.symbolView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    return self;
}

- (void)updateSymbol:(NSString *)symbol tint:(NSColor *)tint {
    self.tintColor = tint;
    CGFloat pt = self.boxSize * 0.48;
    NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:symbol];
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:pt weight:NSFontWeightSemibold];
    self.symbolView.image = [img imageWithSymbolConfiguration:cfg];
    self.symbolView.contentTintColor = tint;
    [self setNeedsDisplay:YES];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect rect = NSInsetRect(self.bounds, 0.5, 0.5);
    BOOL dark = IsDarkAppearance(self.effectiveAppearance);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:self.wellRadius yRadius:self.wellRadius];

    [NSGraphicsContext saveGraphicsState];
    [path addClip];
    BOOL reduceTrans = ReducedTransparencyEnabled();
    if (reduceTrans) {
        [[self.tintColor colorWithAlphaComponent:(dark ? 0.28 : 0.16)] setFill];
        [path fill];
    } else {
        // Airy translucent Liquid Glass well so icons feel light and glassy
        NSColor *topC = [self.tintColor colorWithAlphaComponent:(dark ? 0.20 : 0.12)];
        NSColor *botC = [self.tintColor colorWithAlphaComponent:(dark ? 0.08 : 0.04)];
        [[[NSGradient alloc] initWithStartingColor:topC endingColor:botC] drawInRect:rect angle:-90.0];
        [(dark ? [NSColor colorWithWhite:1.0 alpha:0.22] : [NSColor colorWithWhite:1.0 alpha:0.85]) setFill];
        NSRectFillUsingOperation(NSMakeRect(rect.origin.x, NSMaxY(rect) - 1.0, rect.size.width, 1.0), NSCompositingOperationSourceOver);
    }
    [NSGraphicsContext restoreGraphicsState];

    [[self.tintColor colorWithAlphaComponent:(dark ? 0.26 : 0.18)] setStroke];
    path.lineWidth = 0.75;
    [path stroke];
}

@end

#pragma mark - Level 2 · Interactive Stat Tile (hover + active ring)

@interface UpStatTileView : NSView
@property (nonatomic, strong) UpGlassIconWell *well;
@property (nonatomic, strong) NSTextField *valueLabel;
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSColor *accentTint;
@property (nonatomic) NSInteger targetTab;
@property (nonatomic) BOOL hovered;
@property (nonatomic) BOOL activeState;
@property (nonatomic, strong) NSTrackingArea *hoverArea;
@property (nonatomic, copy) void (^onClick)(NSInteger tab);
@end

@implementation UpStatTileView

- (instancetype)initWithSymbol:(NSString *)symbol title:(NSString *)title tint:(NSColor *)tint targetTab:(NSInteger)tab {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    _accentTint = tint;
    _targetTab = tab;

    self.well = [[UpGlassIconWell alloc] initWithSymbol:symbol tint:tint size:30.0 radius:9.0 symbolPointSize:14.0];
    [self addSubview:self.well];

    self.valueLabel = [NSTextField labelWithString:@"0"];
    self.valueLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.valueLabel.font = [NSFont monospacedDigitSystemFontOfSize:17.5 weight:NSFontWeightBold];
    self.valueLabel.textColor = [NSColor labelColor];
    [self.valueLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addSubview:self.valueLabel];

    self.titleLabel = [NSTextField labelWithString:title];
    self.titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.titleLabel.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium];
    self.titleLabel.textColor = [NSColor secondaryLabelColor];
    self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.titleLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addSubview:self.titleLabel];

    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintEqualToConstant:46.0],

        [self.well.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:8],
        [self.well.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],

        [self.valueLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:5],
        [self.valueLabel.leadingAnchor constraintEqualToAnchor:self.well.trailingAnchor constant:9],
        [self.valueLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-8],

        [self.titleLabel.topAnchor constraintEqualToAnchor:self.valueLabel.bottomAnchor constant:0],
        [self.titleLabel.leadingAnchor constraintEqualToAnchor:self.valueLabel.leadingAnchor],
        [self.titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-8],
    ]];
    return self;
}

- (void)setActiveState:(BOOL)activeState {
    if (_activeState != activeState) {
        _activeState = activeState;
        [self setNeedsDisplay:YES];
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverArea) [self removeTrackingArea:self.hoverArea];
    if (self.targetTab < 0) return;
    self.hoverArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                  options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect)
                                                    owner:self
                                                 userInfo:nil];
    [self addTrackingArea:self.hoverArea];
}

- (void)resetCursorRects {
    if (self.targetTab >= 0) {
        [self addCursorRect:self.bounds cursor:[NSCursor pointingHandCursor]];
    }
}

- (void)mouseEntered:(NSEvent *)event {
    if (self.targetTab < 0) return;
    self.hovered = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event {
    self.hovered = NO;
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)event {
    if (self.targetTab >= 0 && self.onClick) {
        self.onClick(self.targetTab);
    }
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    if (!self.hovered && !self.activeState) return;
    NSRect rect = NSInsetRect(self.bounds, 0.5, 0.5);
    BOOL dark = IsDarkAppearance(self.effectiveAppearance);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:11.0 yRadius:11.0];

    if (self.activeState) {
        [[self.accentTint colorWithAlphaComponent:(dark ? 0.16 : 0.10)] setFill];
        [path fill];
        [[self.accentTint colorWithAlphaComponent:(dark ? 0.30 : 0.22)] setStroke];
        path.lineWidth = 0.75;
        [path stroke];
    } else if (self.hovered) {
        [[NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.07 : 0.045)] setFill];
        [path fill];
    }
}

@end

#pragma mark - Level 2 · Sliding Liquid Glass Tab Bar (concentric 11 = 8 + 3)

@interface UpGlassTabIndicator : NSView
@end

@implementation UpGlassTabIndicator
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirtyRect {
    NSRect rect = NSInsetRect(self.bounds, 0.5, 0.5);
    if (rect.size.width <= 2 || rect.size.height <= 2) return;
    BOOL dark = IsDarkAppearance(self.effectiveAppearance);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:8.0 yRadius:8.0];

    [NSGraphicsContext saveGraphicsState];
    [path addClip];
    NSColor *topC = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.20]
        : [NSColor colorWithWhite:1.0 alpha:0.96];
    NSColor *botC = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.12]
        : [NSColor colorWithSRGBRed:0.95 green:0.97 blue:1.0 alpha:0.86];
    [[[NSGradient alloc] initWithStartingColor:topC endingColor:botC] drawInRect:rect angle:-90.0];
    [NSGraphicsContext restoreGraphicsState];

    [[NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.18 : 0.09)] setStroke];
    path.lineWidth = 0.75;
    [path stroke];
}
@end

@interface UpGlassTabBar : NSView
@property (nonatomic, strong) NSMutableArray<NSButton *> *buttons;
@property (nonatomic, strong) UpGlassTabIndicator *indicator;
@property (nonatomic) NSInteger selectedIndex;
@property (nonatomic, copy) void (^onSelect)(NSInteger idx);
- (instancetype)initWithTitles:(NSArray<NSString *> *)titles;
- (void)setTitle:(NSString *)title atIndex:(NSInteger)idx;
- (void)selectIndex:(NSInteger)idx animated:(BOOL)animated;
@end

@implementation UpGlassTabBar

- (instancetype)initWithTitles:(NSArray<NSString *> *)titles {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;
    _buttons = [NSMutableArray array];
    _selectedIndex = 0;

    self.indicator = [[UpGlassTabIndicator alloc] initWithFrame:NSZeroRect];
    self.indicator.wantsLayer = YES;
    self.indicator.layer.shadowColor = [[NSColor blackColor] CGColor];
    self.indicator.layer.shadowOpacity = 0.09f;
    self.indicator.layer.shadowOffset = CGSizeMake(0, -1);
    self.indicator.layer.shadowRadius = 3.0;
    [self addSubview:self.indicator];

    NSStackView *stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    stack.spacing = 2.0;
    stack.alignment = NSLayoutAttributeCenterY;
    [self addSubview:stack];

    for (NSUInteger i = 0; i < titles.count; i++) {
        NSButton *b = [NSButton buttonWithTitle:titles[i] target:self action:@selector(tabClicked:)];
        b.translatesAutoresizingMaskIntoConstraints = NO;
        b.bordered = NO;
        b.bezelStyle = NSBezelStyleRegularSquare;
        b.tag = (NSInteger)i;
        b.font = [NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightMedium];
        b.focusRingType = NSFocusRingTypeExterior;
        [b setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [b.heightAnchor constraintEqualToConstant:26.0].active = YES;
        [stack addArrangedSubview:b];
        [self.buttons addObject:b];
    }

    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintEqualToConstant:32.0],
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:3.0],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-3.0],
        [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];

    [self updateButtonStyles];
    return self;
}

- (void)setTitle:(NSString *)title atIndex:(NSInteger)idx {
    if (idx < 0 || (NSUInteger)idx >= self.buttons.count) return;
    // Add balanced horizontal padding inside each borderless button title
    self.buttons[(NSUInteger)idx].title = [NSString stringWithFormat:@"  %@  ", title];
    [self updateButtonStyles];
    [self layoutSubtreeIfNeeded];
    [self repositionIndicatorAnimated:NO];
}

- (void)selectIndex:(NSInteger)idx animated:(BOOL)animated {
    if (idx < 0 || (NSUInteger)idx >= self.buttons.count) return;
    self.selectedIndex = idx;
    [self updateButtonStyles];
    [self repositionIndicatorAnimated:animated];
}

- (void)tabClicked:(NSButton *)sender {
    [self selectIndex:sender.tag animated:YES];
    if (self.onSelect) self.onSelect(sender.tag);
}

- (void)updateButtonStyles {
    for (NSUInteger i = 0; i < self.buttons.count; i++) {
        NSButton *b = self.buttons[i];
        BOOL sel = ((NSInteger)i == self.selectedIndex);
        NSFont *f = [NSFont monospacedDigitSystemFontOfSize:11.5 weight:(sel ? NSFontWeightSemibold : NSFontWeightMedium)];
        NSColor *c = sel ? [NSColor labelColor] : [NSColor secondaryLabelColor];
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.alignment = NSTextAlignmentCenter;
        b.attributedTitle = [[NSAttributedString alloc] initWithString:b.title attributes:@{
            NSFontAttributeName: f,
            NSForegroundColorAttributeName: c,
            NSParagraphStyleAttributeName: ps,
        }];
    }
}

- (void)layout {
    [super layout];
    [self repositionIndicatorAnimated:NO];
}

- (void)repositionIndicatorAnimated:(BOOL)animated {
    if (self.selectedIndex < 0 || (NSUInteger)self.selectedIndex >= self.buttons.count) return;
    NSButton *target = self.buttons[(NSUInteger)self.selectedIndex];
    NSRect targetFrame = [self convertRect:target.bounds fromView:target];
    if (targetFrame.size.width <= 0) return;

    if (animated && !ReducedMotionEnabled()) {
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.22;
            ctx.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];
            self.indicator.animator.frame = targetFrame;
        } completionHandler:nil];
    } else {
        self.indicator.frame = targetFrame;
    }
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self updateButtonStyles];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect rect = NSInsetRect(self.bounds, 0.5, 0.5);
    BOOL dark = IsDarkAppearance(self.effectiveAppearance);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:11.0 yRadius:11.0];

    [(dark ? [NSColor colorWithWhite:1.0 alpha:0.08] : [NSColor colorWithWhite:0.0 alpha:0.055]) setFill];
    [path fill];

    [(dark ? [NSColor colorWithWhite:1.0 alpha:0.12] : [NSColor colorWithWhite:0.0 alpha:0.075]) setStroke];
    path.lineWidth = 0.75;
    [path stroke];
}

@end

#pragma mark - Level 2 · Borderless Embedded Liquid Glass Search Field

@interface UpGlassSearchView : NSView <NSTextFieldDelegate>
@property (nonatomic, strong) NSImageView *magIcon;
@property (nonatomic, strong) NSTextField *textField;
@property (nonatomic, strong) NSButton *clearButton;
@property (nonatomic) BOOL editing;
@property (nonatomic, copy) void (^onTextChanged)(NSString *text);
- (NSString *)query;
- (void)clearQuery;
- (void)focus;
@end

@implementation UpGlassSearchView

- (instancetype)initWithPlaceholder:(NSString *)placeholder {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.wantsLayer = YES;

    self.magIcon = [[NSImageView alloc] initWithFrame:NSZeroRect];
    self.magIcon.translatesAutoresizingMaskIntoConstraints = NO;
    NSImage *mag = [NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:@"Поиск"];
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:12.5 weight:NSFontWeightMedium];
    self.magIcon.image = [mag imageWithSymbolConfiguration:cfg];
    self.magIcon.contentTintColor = [NSColor secondaryLabelColor];
    [self addSubview:self.magIcon];

    self.textField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    self.textField.translatesAutoresizingMaskIntoConstraints = NO;
    self.textField.bordered = NO;
    self.textField.drawsBackground = NO;
    self.textField.focusRingType = NSFocusRingTypeNone;
    self.textField.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
    self.textField.textColor = [NSColor labelColor];
    self.textField.placeholderString = placeholder;
    self.textField.lineBreakMode = NSLineBreakByTruncatingTail;
    self.textField.usesSingleLineMode = YES;
    self.textField.delegate = self;
    [self addSubview:self.textField];

    self.clearButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"xmark.circle.fill" accessibilityDescription:@"Очистить"]
                                          target:self
                                          action:@selector(clearClicked:)];
    self.clearButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.clearButton.bordered = NO;
    self.clearButton.contentTintColor = [NSColor tertiaryLabelColor];
    self.clearButton.hidden = YES;
    [self addSubview:self.clearButton];

    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintEqualToConstant:32.0],

        [self.magIcon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
        [self.magIcon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.magIcon.widthAnchor constraintEqualToConstant:15],
        [self.magIcon.heightAnchor constraintEqualToConstant:15],

        [self.textField.leadingAnchor constraintEqualToAnchor:self.magIcon.trailingAnchor constant:6],
        [self.textField.trailingAnchor constraintEqualToAnchor:self.clearButton.leadingAnchor constant:-4],
        [self.textField.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],

        [self.clearButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
        [self.clearButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.clearButton.widthAnchor constraintEqualToConstant:16],
        [self.clearButton.heightAnchor constraintEqualToConstant:16],
    ]];
    return self;
}

- (NSString *)query {
    return self.textField.stringValue ?: @"";
}

- (void)clearQuery {
    self.textField.stringValue = @"";
    self.clearButton.hidden = YES;
    if (self.onTextChanged) self.onTextChanged(@"");
}

- (void)focus {
    [self.window makeFirstResponder:self.textField];
}

- (void)clearClicked:(id)sender {
    [self clearQuery];
    [self focus];
}

- (void)controlTextDidBeginEditing:(NSNotification *)obj {
    self.editing = YES;
    [self setNeedsDisplay:YES];
}

- (void)controlTextDidEndEditing:(NSNotification *)obj {
    self.editing = NO;
    [self setNeedsDisplay:YES];
}

- (void)controlTextDidChange:(NSNotification *)obj {
    NSString *s = self.textField.stringValue ?: @"";
    self.clearButton.hidden = (s.length == 0);
    if (self.onTextChanged) self.onTextChanged(s);
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect rect = NSInsetRect(self.bounds, 0.75, 0.75);
    BOOL dark = IsDarkAppearance(self.effectiveAppearance);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:11.0 yRadius:11.0];

    [NSGraphicsContext saveGraphicsState];
    [path addClip];
    NSColor *topC = dark
        ? [NSColor colorWithWhite:1.0 alpha:(self.editing ? 0.13 : 0.095)]
        : [NSColor colorWithWhite:1.0 alpha:(self.editing ? 0.90 : 0.72)];
    NSColor *botC = dark
        ? [NSColor colorWithWhite:1.0 alpha:(self.editing ? 0.08 : 0.055)]
        : [NSColor colorWithSRGBRed:0.95 green:0.97 blue:1.0 alpha:(self.editing ? 0.76 : 0.56)];
    [[[NSGradient alloc] initWithStartingColor:topC endingColor:botC] drawInRect:rect angle:-90.0];
    [NSGraphicsContext restoreGraphicsState];

    if (self.editing) {
        [[[NSColor controlAccentColor] colorWithAlphaComponent:0.75] setStroke];
        path.lineWidth = 1.5;
    } else {
        [(dark ? [NSColor colorWithWhite:1.0 alpha:0.14] : [NSColor colorWithWhite:0.0 alpha:0.09]) setStroke];
        path.lineWidth = 0.75;
    }
    [path stroke];
}

@end

#pragma mark - Concentric Liquid Glass Table Row View & Single-Hover Table View

@interface UpAppRowView : NSTableRowView
@property (nonatomic) BOOL hovered;
@property (nonatomic) BOOL showBottomSeparator;
@end

@implementation UpAppRowView

- (void)prepareForReuse {
    [super prepareForReuse];
    self.hovered = NO;
}

- (void)setHovered:(BOOL)hovered {
    if (_hovered != hovered) {
        _hovered = hovered;
        [self setNeedsDisplay:YES];
    }
}

- (void)drawBackgroundInRect:(NSRect)dirtyRect {
    BOOL dark = IsDarkAppearance(self.effectiveAppearance);
    if (self.hovered && !self.selected) {
        NSRect inset = NSInsetRect(self.bounds, 6.0, 2.0);
        NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:inset xRadius:10.0 yRadius:10.0];
        [[NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.055 : 0.032)] setFill];
        [p fill];
    }

    if (self.showBottomSeparator && !self.selected) {
        NSRect sep = NSMakeRect(60.0, self.bounds.size.height - 0.5, MAX(0.0, self.bounds.size.width - 74.0), 0.5);
        [[NSColor colorWithWhite:(dark ? 1.0 : 0.0) alpha:(dark ? 0.08 : 0.06)] setFill];
        NSRectFillUsingOperation(sep, NSCompositingOperationSourceOver);
    }
}

- (void)drawSelectionInRect:(NSRect)dirtyRect {
    if (self.selectionHighlightStyle == NSTableViewSelectionHighlightStyleNone) return;
    BOOL dark = IsDarkAppearance(self.effectiveAppearance);
    NSRect inset = NSInsetRect(self.bounds, 6.0, 2.0);
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:inset xRadius:10.0 yRadius:10.0];

    NSColor *accent = [NSColor controlAccentColor];
    [NSGraphicsContext saveGraphicsState];
    [p addClip];
    NSColor *topC = [accent colorWithAlphaComponent:(dark ? 0.24 : 0.14)];
    NSColor *botC = [accent colorWithAlphaComponent:(dark ? 0.16 : 0.08)];
    // NSTableRowView is flipped (isFlipped == YES), so angle:90 draws topC at top and botC at bottom.
    [[[NSGradient alloc] initWithStartingColor:topC endingColor:botC] drawInRect:inset angle:90.0];
    [NSGraphicsContext restoreGraphicsState];

    [[accent colorWithAlphaComponent:(dark ? 0.36 : 0.24)] setStroke];
    p.lineWidth = 0.75;
    [p stroke];
}

- (NSBackgroundStyle)interiorBackgroundStyle {
    return NSBackgroundStyleNormal;
}

@end

@interface UpTableView : NSTableView
@property (nonatomic) NSInteger hoveredRowIndex;
@property (nonatomic, strong) NSTrackingArea *tableHoverArea;
- (void)clearHover;
@end

@implementation UpTableView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _hoveredRowIndex = -1;
    }
    return self;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.tableHoverArea) [self removeTrackingArea:self.tableHoverArea];
    self.tableHoverArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:(NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect)
                                                         owner:self
                                                      userInfo:nil];
    [self addTrackingArea:self.tableHoverArea];
}

- (void)setHoveredRowIndex:(NSInteger)newRow {
    if (_hoveredRowIndex == newRow) return;
    NSInteger oldRow = _hoveredRowIndex;
    _hoveredRowIndex = newRow;

    if (oldRow >= 0 && oldRow < self.numberOfRows) {
        NSTableRowView *rv = [self rowViewAtRow:oldRow makeIfNecessary:NO];
        if ([rv isKindOfClass:[UpAppRowView class]]) {
            ((UpAppRowView *)rv).hovered = NO;
        }
    }
    if (newRow >= 0 && newRow < self.numberOfRows) {
        NSTableRowView *rv = [self rowViewAtRow:newRow makeIfNecessary:NO];
        if ([rv isKindOfClass:[UpAppRowView class]]) {
            ((UpAppRowView *)rv).hovered = YES;
        }
    }
}

- (void)clearHover {
    self.hoveredRowIndex = -1;
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    self.hoveredRowIndex = [self rowAtPoint:pt];
}

- (void)mouseEntered:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    self.hoveredRowIndex = [self rowAtPoint:pt];
}

- (void)mouseExited:(NSEvent *)event {
    [self clearHover];
}

- (void)scrollWheel:(NSEvent *)event {
    [self clearHover];
    [super scrollWheel:event];
}

- (void)reloadData {
    [self clearHover];
    [super reloadData];
}

@end

#pragma mark - App Row Model

@interface UpAppItem : NSObject
@property (nonatomic, copy) NSString *appId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *bundlePath;
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *currentVersion;
@property (nonatomic, copy) NSString *currentBuild;
@property (nonatomic, copy) NSString *latestVersion;
@property (nonatomic, copy) NSString *latestBuild;
@property (nonatomic) uint32_t status;
@property (nonatomic) uint32_t source;
@property (nonatomic) uint32_t updateKind;
@property (nonatomic, copy) NSString *downloadUrl;
@property (nonatomic, copy) NSString *releasePageUrl;
@property (nonatomic, copy) NSString *githubRepo;
@property (nonatomic, copy) NSString *caskToken;
@property (nonatomic, copy) NSString *releaseNotes;
@property (nonatomic, copy) NSString *sourceDetail;
@property (nonatomic, copy) NSString *statusMessage;
@property (nonatomic) BOOL isIgnored;
@end

@implementation UpAppItem
@end

#pragma mark - App Table Cell View

@interface UpAppCellView : NSTableCellView
@property (nonatomic, strong) NSImageView *appIconView;
@property (nonatomic, strong) NSTextField *nameLabel;
@property (nonatomic, strong) UpGlassPillView *sourcePill;
@property (nonatomic, strong) NSTextField *subtitleLabel;
@property (nonatomic, strong) NSTextField *versionLabel;
@property (nonatomic, strong) NSTextField *metaStatusLabel;
@property (nonatomic, strong) UpGlassButton *actionButton;
@property (nonatomic, strong) NSImageView *doneCheckView;
@property (nonatomic, strong) NSProgressIndicator *rowSpinner;
@property (nonatomic, strong) NSProgressIndicator *rowProgressBar;
@property (nonatomic, copy) NSString *boundAppId;
@end

@implementation UpAppCellView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (!self) return nil;

    self.appIconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
    self.appIconView.translatesAutoresizingMaskIntoConstraints = NO;
    self.appIconView.imageScaling = NSImageScaleProportionallyUpOrDown;
    [self addSubview:self.appIconView];

    self.nameLabel = [NSTextField labelWithString:@""];
    self.nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.nameLabel.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
    self.nameLabel.textColor = [NSColor labelColor];
    self.nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.nameLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addSubview:self.nameLabel];

    self.sourcePill = [[UpGlassPillView alloc] initWithHeight:18.0 fontSize:10.0];
    [self addSubview:self.sourcePill];

    self.subtitleLabel = [NSTextField labelWithString:@""];
    self.subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.subtitleLabel.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
    self.subtitleLabel.textColor = [NSColor secondaryLabelColor];
    self.subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.subtitleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addSubview:self.subtitleLabel];

    self.versionLabel = [NSTextField labelWithString:@""];
    self.versionLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.versionLabel.alignment = NSTextAlignmentRight;
    self.versionLabel.font = [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightMedium];
    self.versionLabel.lineBreakMode = NSLineBreakByTruncatingHead;
    [self addSubview:self.versionLabel];

    self.metaStatusLabel = [NSTextField labelWithString:@""];
    self.metaStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.metaStatusLabel.alignment = NSTextAlignmentRight;
    self.metaStatusLabel.font = [NSFont monospacedDigitSystemFontOfSize:10.5 weight:NSFontWeightRegular];
    self.metaStatusLabel.textColor = [NSColor secondaryLabelColor];
    self.metaStatusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:self.metaStatusLabel];

    self.actionButton = [UpGlassButton buttonWithTitle:@"Обновить" symbolName:nil style:UpGlassButtonStylePrimary target:nil action:nil];
    self.actionButton.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold];
    [self addSubview:self.actionButton];

    self.doneCheckView = [[NSImageView alloc] initWithFrame:NSZeroRect];
    self.doneCheckView.translatesAutoresizingMaskIntoConstraints = NO;
    NSImage *chk = [NSImage imageWithSystemSymbolName:@"checkmark.circle.fill" accessibilityDescription:@"Актуально"];
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:17 weight:NSFontWeightRegular];
    self.doneCheckView.image = [chk imageWithSymbolConfiguration:cfg];
    self.doneCheckView.contentTintColor = [NSColor systemGreenColor];
    self.doneCheckView.hidden = YES;
    [self addSubview:self.doneCheckView];

    self.rowSpinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.rowSpinner.translatesAutoresizingMaskIntoConstraints = NO;
    self.rowSpinner.style = NSProgressIndicatorStyleSpinning;
    self.rowSpinner.controlSize = NSControlSizeSmall;
    self.rowSpinner.displayedWhenStopped = NO;
    [self addSubview:self.rowSpinner];

    self.rowProgressBar = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.rowProgressBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.rowProgressBar.style = NSProgressIndicatorStyleBar;
    self.rowProgressBar.indeterminate = NO;
    self.rowProgressBar.minValue = 0.0;
    self.rowProgressBar.maxValue = 100.0;
    self.rowProgressBar.hidden = YES;
    [self addSubview:self.rowProgressBar];

    [NSLayoutConstraint activateConstraints:@[
        [self.appIconView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14],
        [self.appIconView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.appIconView.widthAnchor constraintEqualToConstant:34],
        [self.appIconView.heightAnchor constraintEqualToConstant:34],

        [self.nameLabel.leadingAnchor constraintEqualToAnchor:self.appIconView.trailingAnchor constant:12],
        [self.nameLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:9],

        [self.sourcePill.leadingAnchor constraintEqualToAnchor:self.nameLabel.trailingAnchor constant:8],
        [self.sourcePill.centerYAnchor constraintEqualToAnchor:self.nameLabel.centerYAnchor],
        [self.sourcePill.trailingAnchor constraintLessThanOrEqualToAnchor:self.versionLabel.leadingAnchor constant:-10],

        [self.subtitleLabel.leadingAnchor constraintEqualToAnchor:self.nameLabel.leadingAnchor],
        [self.subtitleLabel.topAnchor constraintEqualToAnchor:self.nameLabel.bottomAnchor constant:2],
        [self.subtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.versionLabel.leadingAnchor constant:-10],

        [self.versionLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:9],
        [self.versionLabel.widthAnchor constraintEqualToConstant:210],
        [self.versionLabel.trailingAnchor constraintEqualToAnchor:self.actionButton.leadingAnchor constant:-14],

        [self.metaStatusLabel.topAnchor constraintEqualToAnchor:self.versionLabel.bottomAnchor constant:2],
        [self.metaStatusLabel.leadingAnchor constraintEqualToAnchor:self.versionLabel.leadingAnchor],
        [self.metaStatusLabel.trailingAnchor constraintEqualToAnchor:self.versionLabel.trailingAnchor],

        [self.actionButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.actionButton.widthAnchor constraintEqualToConstant:98],
        [self.actionButton.heightAnchor constraintEqualToConstant:26],
        [self.actionButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],

        [self.doneCheckView.centerXAnchor constraintEqualToAnchor:self.actionButton.centerXAnchor],
        [self.doneCheckView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.doneCheckView.widthAnchor constraintEqualToConstant:20],
        [self.doneCheckView.heightAnchor constraintEqualToConstant:20],

        [self.rowSpinner.centerXAnchor constraintEqualToAnchor:self.actionButton.centerXAnchor],
        [self.rowSpinner.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],

        [self.rowProgressBar.centerXAnchor constraintEqualToAnchor:self.actionButton.centerXAnchor],
        [self.rowProgressBar.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.rowProgressBar.widthAnchor constraintEqualToConstant:92],
    ]];

    return self;
}

@end

#pragma mark - Custom Window (handles Esc cleanly)

@interface UpMainWindow : NSWindow
@property (nonatomic, copy) void (^onEscapePressed)(void);
@end

@implementation UpMainWindow
- (void)cancelOperation:(id)sender {
    if (self.onEscapePressed) {
        self.onEscapePressed();
    }
}
@end

#pragma mark - Main App Delegate & Window Controller

@interface UpMacAppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSMenuItemValidation, UNUserNotificationCenterDelegate>

@property (nonatomic, strong) UpMainWindow *window;

// Header
@property (nonatomic, strong) UpGlassPillView *headerStatusPill;
@property (nonatomic, strong) UpGlassButton *updateAllButton;
@property (nonatomic, strong) UpGlassButton *checkButton;
@property (nonatomic, strong) UpGlassButton *themeButton;
@property (nonatomic, strong) UpGlassButton *settingsButton;

// Summary Card Tiles
@property (nonatomic, strong) UpStatTileView *tileUpdates;
@property (nonatomic, strong) UpStatTileView *tileUpToDate;
@property (nonatomic, strong) UpStatTileView *tileUnknown;
@property (nonatomic, strong) UpStatTileView *tileAppStore;
@property (nonatomic, strong) NSTextField *progressLabel;
@property (nonatomic, strong) NSProgressIndicator *progressBar;

// Filter & Search
@property (nonatomic, strong) UpGlassTabBar *filterTabs;
@property (nonatomic, strong) UpGlassSearchView *searchView;

// Toast Banner
@property (nonatomic, strong) UpGlassCardView *toastBanner;
@property (nonatomic, strong) NSLayoutConstraint *toastHeight;
@property (nonatomic, strong) NSImageView *toastIconView;
@property (nonatomic, strong) NSTextField *toastLabel;
@property (nonatomic) NSInteger toastGen;

// Table & Empty State
@property (nonatomic, strong) UpTableView *tableView;
@property (nonatomic, strong) NSView *emptyStateView;
@property (nonatomic, strong) UpGlassIconWell *emptyIconWell;
@property (nonatomic, strong) NSTextField *emptyTitleLabel;
@property (nonatomic, strong) NSTextField *emptyHintLabel;

// Inspector Panel
@property (nonatomic, strong) UpGlassCardView *inspectorCard;
@property (nonatomic, strong) NSLayoutConstraint *inspectorHeight;
@property (nonatomic, strong) NSTextField *inspectorTitle;
@property (nonatomic, strong) NSTextField *inspectorMeta;
@property (nonatomic, strong) NSTextView *inspectorNotes;
@property (nonatomic, strong) UpGlassButton *inspectorReleaseBtn;
@property (nonatomic, strong) UpGlassButton *inspectorGithubBtn;
@property (nonatomic, strong) UpGlassButton *inspectorFinderBtn;
@property (nonatomic, strong) UpGlassButton *inspectorIgnoreBtn;

// Footer
@property (nonatomic, strong) NSTextField *footerLeft;
@property (nonatomic, strong) NSTextField *footerRight;

// Data & State
@property (nonatomic, strong) NSArray<UpAppItem *> *allApps;
@property (nonatomic, strong) NSArray<UpAppItem *> *filteredApps;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *updatingStages;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *updatingPercents;
@property (nonatomic, strong) NSCache<NSString *, NSImage *> *iconCache;
@property (nonatomic, strong) NSMutableSet<NSString *> *notifiedUpdateKeys;

@property (nonatomic) NSUInteger updatesCount;
@property (nonatomic) NSUInteger autoUpdatesCount;
@property (nonatomic) NSUInteger upToDateCount;
@property (nonatomic) NSUInteger unknownCount;
@property (nonatomic) NSUInteger ignoredCount;
@property (nonatomic) NSUInteger appStoreCount;
@property (nonatomic) uint64_t lastCheckEpoch;
@property (nonatomic) uint32_t checkIntervalHours;
@property (nonatomic) BOOL notifyOnUpdates;
@property (nonatomic) BOOL includePrereleases;
@property (nonatomic) uint32_t themeMode;
@property (nonatomic) BOOL isChecking;
@property (nonatomic) BOOL isUpdatingAll;
@property (nonatomic) BOOL hasCompletedFirstCheck;
@property (nonatomic, copy) NSString *lastPillSignature;

@property (nonatomic, strong) NSTimer *scheduleTimer;
@property (nonatomic, strong) dispatch_queue_t workQueue;
@property (nonatomic, copy) NSString *selectedAppId;

- (void)reloadRowForAppId:(NSString *)appId;
- (NSString *)appNameForId:(NSString *)appId;

@end

static void OnCheckProgress(size_t done, size_t total, const char *label, void *ctx) {
    UpMacAppDelegate *self = (__bridge UpMacAppDelegate *)ctx;
    NSString *lbl = StrOrEmpty(label);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.isChecking) return;
        self.progressBar.hidden = NO;
        if (total > 0 && done > 0) {
            self.progressBar.indeterminate = NO;
            self.progressBar.maxValue = (double)total;
            self.progressBar.doubleValue = (double)done;
            self.progressLabel.stringValue = [NSString stringWithFormat:@"Проверка %zu/%zu: %@", done, total, lbl];
        } else {
            self.progressBar.indeterminate = YES;
            [self.progressBar startAnimation:nil];
            self.progressLabel.stringValue = lbl;
        }
    });
}

typedef struct {
    void *delegate_ptr;
    const void *app_id_ptr;
} StageCtx;

static NSInteger ExtractPercentFromStage(NSString *stage) {
    NSRange pctRange = [stage rangeOfString:@"%"];
    if (pctRange.location == NSNotFound || pctRange.location == 0) return -1;
    NSInteger end = (NSInteger)pctRange.location;
    NSInteger start = end - 1;
    while (start >= 0 && isdigit([stage characterAtIndex:(NSUInteger)start])) {
        start--;
    }
    start++;
    if (start >= end) return -1;
    NSString *num = [stage substringWithRange:NSMakeRange((NSUInteger)start, (NSUInteger)(end - start))];
    NSInteger val = num.integerValue;
    return (val >= 0 && val <= 100) ? val : -1;
}

static void OnUpdateStage(const char *stage, void *ctx) {
    StageCtx *sc = (StageCtx *)ctx;
    UpMacAppDelegate *self = (__bridge UpMacAppDelegate *)sc->delegate_ptr;
    NSString *appId = (__bridge NSString *)sc->app_id_ptr;
    NSString *st = StrOrEmpty(stage);
    NSInteger pct = ExtractPercentFromStage(st);
    dispatch_async(dispatch_get_main_queue(), ^{
        self.updatingStages[appId] = st;
        if (pct >= 0) {
            self.updatingPercents[appId] = @(pct);
        } else {
            [self.updatingPercents removeObjectForKey:appId];
        }
        [self reloadRowForAppId:appId];
        NSString *appName = [self appNameForId:appId];
        NSString *summary = [NSString stringWithFormat:@"%@: %@", appName, st];
        self.footerLeft.stringValue = summary;
        if (!self.isChecking) {
            self.progressLabel.stringValue = summary;
            self.progressBar.hidden = NO;
            if (pct >= 0) {
                self.progressBar.indeterminate = NO;
                self.progressBar.maxValue = 100.0;
                self.progressBar.doubleValue = (double)pct;
            } else {
                self.progressBar.indeterminate = YES;
                [self.progressBar startAnimation:nil];
            }
        }
    });
}

@implementation UpMacAppDelegate

- (instancetype)init {
    self = [super init];
    if (self) {
        _allApps = @[];
        _filteredApps = @[];
        _updatingStages = [NSMutableDictionary dictionary];
        _updatingPercents = [NSMutableDictionary dictionary];
        _iconCache = [[NSCache alloc] init];
        _iconCache.countLimit = 250;
        _notifiedUpdateKeys = [NSMutableSet set];
        _workQueue = dispatch_queue_create("local.upmac.worker", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)applyThemeMode:(uint32_t)mode {
    self.themeMode = mode;
    NSString *sym = @"circle.lefthalf.filled";
    NSString *tip = @"Тема: Системная (нажмите для смены)";
    if (mode == 1) {
        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
        sym = @"sun.max.fill";
        tip = @"Тема: Светлая (нажмите для смены)";
    } else if (mode == 2) {
        NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        sym = @"moon.fill";
        tip = @"Тема: Тёмная (нажмите для смены)";
    } else {
        NSApp.appearance = nil;
    }
    if (self.themeButton) {
        NSImage *img = [NSImage imageWithSystemSymbolName:sym accessibilityDescription:tip];
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:13.0 weight:NSFontWeightMedium];
        self.themeButton.image = [img imageWithSymbolConfiguration:cfg];
        self.themeButton.toolTip = tip;
    }
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [self setupMainMenu];
    [self setupNotifications];
    [self buildWindow];

    CAppSnapshot *initial = upmac_get_snapshot();
    [self applyThemeMode:initial->theme_mode];
    [self applySnapshot:initial notifyNewUpdates:NO];
    upmac_free_snapshot(initial);

    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];

    [self rescheduleBackgroundTimer];
    [self startCheckForceCatalog:NO silent:NO];

    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(accessibilityOptionsChanged:)
                                                               name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                                                             object:nil];
}

static void RefreshViewTree(NSView *view) {
    if (!view) return;
    if ([view isKindOfClass:[UpGlassCardView class]]) {
        [(UpGlassCardView *)view updateShadow];
    }
    [view setNeedsDisplay:YES];
    for (NSView *sub in view.subviews) {
        RefreshViewTree(sub);
    }
}

- (void)accessibilityOptionsChanged:(NSNotification *)note {
    RefreshViewTree(self.window.contentView);
    [self.tableView reloadData];
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    SEL act = menuItem.action;
    if (act == @selector(selectTheme:)) {
        menuItem.state = ((uint32_t)menuItem.tag == self.themeMode) ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    }
    if (act == @selector(checkClicked:) || act == @selector(forceRefreshCatalog:)) {
        return (!self.isChecking && !self.isUpdatingAll && self.updatingStages.count == 0);
    }
    if (act == @selector(updateAllClicked:)) {
        return (self.autoUpdatesCount > 0 && !self.isChecking && !self.isUpdatingAll && self.updatingStages.count == 0);
    }
    return YES;
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    if (!flag) {
        [self.window makeKeyAndOrderFront:nil];
    }
    return YES;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return (self.checkIntervalHours == 0);
}

- (void)setupNotifications {
    if ([[NSBundle mainBundle] bundleIdentifier].length == 0) return;
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    center.delegate = self;
    [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge)
                          completionHandler:^(BOOL granted, NSError * _Nullable error) {}];
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completionHandler {
    completionHandler(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionSound);
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))completionHandler {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        [self.filterTabs selectIndex:0 animated:YES];
        [self applyFiltersAndReload];
    });
    completionHandler();
}

- (void)sendUpdateNotificationForItems:(NSArray<UpAppItem *> *)newItems {
    if (!self.notifyOnUpdates || newItems.count == 0) return;

    NSString *title = (newItems.count == 1)
        ? [NSString stringWithFormat:@"Доступно обновление: %@", newItems.firstObject.name]
        : [NSString stringWithFormat:@"Доступно обновлений: %lu", (unsigned long)newItems.count];

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSUInteger limit = MIN(newItems.count, (NSUInteger)4);
    for (NSUInteger i = 0; i < limit; i++) {
        UpAppItem *it = newItems[i];
        [parts addObject:[NSString stringWithFormat:@"%@ %@", it.name, it.latestVersion ?: @""]];
    }
    if (newItems.count > limit) {
        [parts addObject:[NSString stringWithFormat:@"и ещё %lu", (unsigned long)(newItems.count - limit)]];
    }
    NSString *body = [parts componentsJoinedByString:@", "];

    if ([[NSBundle mainBundle] bundleIdentifier].length > 0) {
        UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
        content.title = title;
        content.body = body;
        content.sound = [UNNotificationSound defaultSound];
        UNNotificationRequest *req = [UNNotificationRequest requestWithIdentifier:[[NSUUID UUID] UUIDString]
                                                                          content:content
                                                                          trigger:nil];
        [[UNUserNotificationCenter currentNotificationCenter] addNotificationRequest:req withCompletionHandler:nil];
    }
}

- (void)setupMainMenu {
    NSMenu *mainMenu = [[NSMenu alloc] init];

    // App Menu
    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"UpMac"];
    [appMenu addItemWithTitle:[NSString stringWithFormat:@"О программе UpMac v%s (%s)", UPMAC_VERSION, UPMAC_BUILD]
                       action:@selector(showAbout:)
                keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *cfgItem = [[NSMenuItem alloc] initWithTitle:@"Открыть config.json…" action:@selector(openConfigFile:) keyEquivalent:@","];
    cfgItem.target = self;
    [appMenu addItem:cfgItem];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Скрыть UpMac" action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItemWithTitle:@"Выйти из UpMac" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    [mainMenu addItem:appItem];

    // Edit Menu
    NSMenuItem *editItem = [[NSMenuItem alloc] init];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Правка"];
    [editMenu addItemWithTitle:@"Вырезать" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Копировать" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Вставить" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Выбрать всё" action:@selector(selectAll:) keyEquivalent:@"a"];
    [editMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *findItem = [[NSMenuItem alloc] initWithTitle:@"Поиск" action:@selector(focusSearch:) keyEquivalent:@"f"];
    findItem.target = self;
    [editMenu addItem:findItem];
    editItem.submenu = editMenu;
    [mainMenu addItem:editItem];

    // View Menu
    NSMenuItem *viewItem = [[NSMenuItem alloc] init];
    NSMenu *viewMenu = [[NSMenu alloc] initWithTitle:@"Вид"];
    NSMenuItem *tSys = [[NSMenuItem alloc] initWithTitle:@"Системная тема" action:@selector(selectTheme:) keyEquivalent:@""];
    tSys.target = self; tSys.tag = 0;
    NSMenuItem *tLight = [[NSMenuItem alloc] initWithTitle:@"Светлая тема" action:@selector(selectTheme:) keyEquivalent:@""];
    tLight.target = self; tLight.tag = 1;
    NSMenuItem *tDark = [[NSMenuItem alloc] initWithTitle:@"Тёмная тема" action:@selector(selectTheme:) keyEquivalent:@""];
    tDark.target = self; tDark.tag = 2;
    [viewMenu addItem:tSys];
    [viewMenu addItem:tLight];
    [viewMenu addItem:tDark];
    viewItem.submenu = viewMenu;
    [mainMenu addItem:viewItem];

    // Actions Menu
    NSMenuItem *actItem = [[NSMenuItem alloc] init];
    NSMenu *actMenu = [[NSMenu alloc] initWithTitle:@"Обновления"];
    NSMenuItem *chkItem = [[NSMenuItem alloc] initWithTitle:@"Проверить обновления" action:@selector(checkClicked:) keyEquivalent:@"r"];
    chkItem.target = self;
    [actMenu addItem:chkItem];
    NSMenuItem *forceItem = [[NSMenuItem alloc] initWithTitle:@"Обновить каталог Homebrew Cask" action:@selector(forceRefreshCatalog:) keyEquivalent:@"r"];
    forceItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    forceItem.target = self;
    [actMenu addItem:forceItem];
    [actMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *updAll = [[NSMenuItem alloc] initWithTitle:@"Обновить все доступные" action:@selector(updateAllClicked:) keyEquivalent:@"u"];
    updAll.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    updAll.target = self;
    [actMenu addItem:updAll];
    actItem.submenu = actMenu;
    [mainMenu addItem:actItem];

    // Window Menu
    NSMenuItem *winItem = [[NSMenuItem alloc] init];
    NSMenu *winMenu = [[NSMenu alloc] initWithTitle:@"Окно"];
    [winMenu addItemWithTitle:@"Закрыть окно" action:@selector(performClose:) keyEquivalent:@"w"];
    [winMenu addItemWithTitle:@"Свернуть" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    winItem.submenu = winMenu;
    [mainMenu addItem:winItem];

    [NSApp setMainMenu:mainMenu];
}

- (void)showAbout:(id)sender {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"UpMac";
    alert.informativeText = [NSString stringWithFormat:
        @"Версия %s (сборка %s)\n\n"
        @"Нативное macOS-приложение в стиле Apple Liquid Glass Color для проверки и обновления программ не из App Store.\n"
        @"Источники: Sparkle Appcast, Homebrew Cask, GitHub Releases.",
        UPMAC_VERSION, UPMAC_BUILD];
    alert.alertStyle = NSAlertStyleInformational;
    [alert addButtonWithTitle:@"ОК"];
    [alert runModal];
}

- (void)focusSearch:(id)sender {
    [self.searchView focus];
}

- (void)handleEscape {
    if (self.searchView.editing || self.searchView.query.length > 0) {
        [self.searchView clearQuery];
        [self.window makeFirstResponder:self.tableView];
    } else if (!self.toastBanner.hidden) {
        [self hideToast];
    } else if (self.selectedAppId != nil) {
        [self.tableView deselectAll:nil];
        self.selectedAppId = nil;
        [self updateInspectorForSelection];
    }
}

#pragma mark - Window Construction

- (void)buildWindow {
    NSRect frame = NSMakeRect(0, 0, 900, 650);
    NSWindowStyleMask mask = NSWindowStyleMaskTitled |
                             NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable |
                             NSWindowStyleMaskResizable |
                             NSWindowStyleMaskFullSizeContentView;
    self.window = [[UpMainWindow alloc] initWithContentRect:frame styleMask:mask backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"UpMac";
    self.window.titlebarAppearsTransparent = YES;
    self.window.titleVisibility = NSWindowTitleHidden;
    self.window.movableByWindowBackground = YES;
    self.window.minSize = NSMakeSize(680, 480);
    self.window.delegate = self;
    self.window.releasedWhenClosed = NO;
    [self.window setFrameAutosaveName:@"UpMacMainWindow"];
    if (!self.window.isVisible) {
        [self.window center];
    }

    __weak typeof(self) weakSelf = self;
    self.window.onEscapePressed = ^{
        [weakSelf handleEscape];
    };

    UpGlassBackdropView *root = [[UpGlassBackdropView alloc] initWithFrame:frame];
    root.material = NSVisualEffectMaterialUnderWindowBackground;
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    root.state = NSVisualEffectStateFollowsWindowActiveState;
    self.window.contentView = root;

    // 1. Header Bar (82pt left clears macOS traffic lights cleanly)
    NSTextField *titleLabel = [NSTextField labelWithString:@"UpMac"];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.font = [NSFont systemFontOfSize:17.0 weight:NSFontWeightBold];
    [root addSubview:titleLabel];

    self.headerStatusPill = [[UpGlassPillView alloc] initWithHeight:24.0 fontSize:11.5];
    [self.headerStatusPill configureWithText:@"Готов" tint:[NSColor secondaryLabelColor] showDot:YES];
    [root addSubview:self.headerStatusPill];

    self.updateAllButton = [UpGlassButton buttonWithTitle:@"Обновить все"
                                               symbolName:@"arrow.down.circle.fill"
                                                    style:UpGlassButtonStylePrimary
                                                   target:self
                                                   action:@selector(updateAllClicked:)];
    self.updateAllButton.enabled = NO;
    self.updateAllButton.toolTip = @"Автоматически обновить все программы с прямой загрузкой или Homebrew (⌘⇧U)";
    [root addSubview:self.updateAllButton];

    self.checkButton = [UpGlassButton buttonWithTitle:@"Проверить"
                                           symbolName:@"arrow.clockwise"
                                                style:UpGlassButtonStyleSecondary
                                               target:self
                                               action:@selector(checkClicked:)];
    self.checkButton.toolTip = @"Проверить обновления (⌘R; Option+клик — обновить каталог Homebrew Cask)";
    [root addSubview:self.checkButton];

    self.themeButton = [UpGlassButton buttonWithTitle:@""
                                           symbolName:@"circle.lefthalf.filled"
                                                style:UpGlassButtonStyleIcon
                                               target:self
                                               action:@selector(cycleThemeClicked:)];
    self.themeButton.toolTip = @"Переключить тему (Системная / Светлая / Тёмная)";
    [root addSubview:self.themeButton];

    self.settingsButton = [UpGlassButton buttonWithTitle:@""
                                              symbolName:@"gearshape"
                                                   style:UpGlassButtonStyleIcon
                                                  target:self
                                                  action:@selector(showSettingsMenu:)];
    self.settingsButton.toolTip = @"Настройки автопроверки, темы и уведомлений";
    [root addSubview:self.settingsButton];

    // 2. Liquid Glass Summary Card (cornerRadius = 16)
    UpGlassCardView *summaryCard = [[UpGlassCardView alloc] initWithFrame:NSZeroRect];
    summaryCard.translatesAutoresizingMaskIntoConstraints = NO;
    summaryCard.cornerRadius = 16.0;
    [root addSubview:summaryCard];

    void (^jumpTab)(NSInteger) = ^(NSInteger tab) {
        [weakSelf.filterTabs selectIndex:tab animated:YES];
        [weakSelf applyFiltersAndReload];
    };

    self.tileUpdates  = [[UpStatTileView alloc] initWithSymbol:@"arrow.down.circle.fill" title:@"Обновления"    tint:[NSColor controlAccentColor] targetTab:0];
    self.tileUpToDate = [[UpStatTileView alloc] initWithSymbol:@"checkmark.seal.fill"    title:@"Актуальные"    tint:[NSColor systemGreenColor]   targetTab:1];
    self.tileUnknown  = [[UpStatTileView alloc] initWithSymbol:@"questionmark.circle"    title:@"Без источника" tint:[NSColor secondaryLabelColor] targetTab:2];
    self.tileAppStore = [[UpStatTileView alloc] initWithSymbol:@"bag.fill"               title:@"App Store"     tint:[NSColor systemIndigoColor]  targetTab:-1];

    self.tileUpdates.onClick = jumpTab;
    self.tileUpToDate.onClick = jumpTab;
    self.tileUnknown.onClick = jumpTab;

    NSStackView *statsStack = [NSStackView stackViewWithViews:@[self.tileUpdates, self.tileUpToDate, self.tileUnknown, self.tileAppStore]];
    statsStack.translatesAutoresizingMaskIntoConstraints = NO;
    statsStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    statsStack.alignment = NSLayoutAttributeCenterY;
    statsStack.spacing = 6.0;
    [statsStack setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [statsStack setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [summaryCard addSubview:statsStack];

    // Right-aligned container for progress label + bar so neither can ever overlap statsStack
    NSView *progressBox = [[NSView alloc] initWithFrame:NSZeroRect];
    progressBox.translatesAutoresizingMaskIntoConstraints = NO;
    [summaryCard addSubview:progressBox];

    self.progressLabel = [NSTextField labelWithString:@"Подготовка…"];
    self.progressLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.progressLabel.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightMedium];
    self.progressLabel.textColor = [NSColor secondaryLabelColor];
    self.progressLabel.alignment = NSTextAlignmentRight;
    self.progressLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.progressLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [progressBox addSubview:self.progressLabel];

    self.progressBar = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.progressBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.progressBar.style = NSProgressIndicatorStyleBar;
    self.progressBar.indeterminate = YES;
    self.progressBar.hidden = YES;
    [progressBox addSubview:self.progressBar];

    // 3. Sliding Liquid Glass Filter Tabs & Borderless Glass Search Capsule
    self.filterTabs = [[UpGlassTabBar alloc] initWithTitles:@[@"Обновления (0)", @"Все (0)", @"Без источника (0)", @"Скрытые (0)"]];
    [self.filterTabs selectIndex:1 animated:NO];
    self.filterTabs.onSelect = ^(NSInteger idx) {
        [weakSelf applyFiltersAndReload];
    };
    [root addSubview:self.filterTabs];

    self.searchView = [[UpGlassSearchView alloc] initWithPlaceholder:@"Поиск по названию, Bundle ID или источнику…"];
    self.searchView.onTextChanged = ^(NSString *text) {
        [weakSelf applyFiltersAndReload];
    };
    [root addSubview:self.searchView];

    // 4. Collapsible Liquid Glass Toast Banner (Neutral glass + colored status icon + high-contrast labelColor text)
    self.toastBanner = [[UpGlassCardView alloc] initWithFrame:NSZeroRect];
    self.toastBanner.translatesAutoresizingMaskIntoConstraints = NO;
    self.toastBanner.cornerRadius = 11.0;
    self.toastBanner.elevated = YES;
    self.toastBanner.hidden = YES;
    [root addSubview:self.toastBanner];

    self.toastIconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
    self.toastIconView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.toastBanner addSubview:self.toastIconView];

    self.toastLabel = [NSTextField labelWithString:@""];
    self.toastLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.toastLabel.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightMedium];
    self.toastLabel.textColor = [NSColor labelColor];
    self.toastLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.toastBanner addSubview:self.toastLabel];

    NSButton *toastClose = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Закрыть"]
                                              target:self
                                              action:@selector(hideToast)];
    toastClose.translatesAutoresizingMaskIntoConstraints = NO;
    toastClose.bordered = NO;
    toastClose.contentTintColor = [NSColor secondaryLabelColor];
    [self.toastBanner addSubview:toastClose];

    // 5. Content Layer Table Container (Apple HIG Two-Layer Model: calm high-contrast surface, concentric 16 = 12 + 4)
    UpGlassCardView *tableContainer = [[UpGlassCardView alloc] initWithFrame:NSZeroRect];
    tableContainer.translatesAutoresizingMaskIntoConstraints = NO;
    tableContainer.cornerRadius = 16.0;
    tableContainer.contentLayerSurface = YES;
    [root addSubview:tableContainer];

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.hasVerticalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.drawsBackground = NO;
    scrollView.borderType = NSNoBorder;
    scrollView.wantsLayer = YES;
    scrollView.layer.cornerRadius = 12.0;
    scrollView.layer.masksToBounds = YES;

    self.tableView = [[UpTableView alloc] initWithFrame:NSZeroRect];
    self.tableView.headerView = nil;
    self.tableView.backgroundColor = [NSColor clearColor];
    self.tableView.rowHeight = 54.0;
    self.tableView.intercellSpacing = NSMakeSize(0, 0);
    self.tableView.usesAlternatingRowBackgroundColors = NO;
    self.tableView.style = NSTableViewStylePlain;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;

    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"app"];
    col.resizingMask = NSTableColumnAutoresizingMask;
    [self.tableView addTableColumn:col];
    self.tableView.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;

    NSMenu *ctxMenu = [[NSMenu alloc] initWithTitle:@"RowContext"];
    ctxMenu.delegate = self;
    self.tableView.menu = ctxMenu;

    scrollView.documentView = self.tableView;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(tableWillScroll:)
                                                 name:NSScrollViewWillStartLiveScrollNotification
                                               object:scrollView];
    [tableContainer addSubview:scrollView];

    // Polished Empty State Stack
    self.emptyStateView = [[NSView alloc] initWithFrame:NSZeroRect];
    self.emptyStateView.translatesAutoresizingMaskIntoConstraints = NO;
    self.emptyStateView.hidden = YES;
    [tableContainer addSubview:self.emptyStateView];

    self.emptyIconWell = [[UpGlassIconWell alloc] initWithSymbol:@"checkmark.seal.fill" tint:[NSColor systemGreenColor] size:46.0 radius:13.0 symbolPointSize:22.0];
    [self.emptyStateView addSubview:self.emptyIconWell];

    self.emptyTitleLabel = [NSTextField labelWithString:@""];
    self.emptyTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.emptyTitleLabel.font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightSemibold];
    self.emptyTitleLabel.textColor = [NSColor labelColor];
    self.emptyTitleLabel.alignment = NSTextAlignmentCenter;
    [self.emptyStateView addSubview:self.emptyTitleLabel];

    self.emptyHintLabel = [NSTextField labelWithString:@""];
    self.emptyHintLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.emptyHintLabel.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];
    self.emptyHintLabel.textColor = [NSColor secondaryLabelColor];
    self.emptyHintLabel.alignment = NSTextAlignmentCenter;
    [self.emptyStateView addSubview:self.emptyHintLabel];

    // 6. Collapsible Liquid Glass Bottom Inspector Panel (cornerRadius = 15)
    self.inspectorCard = [[UpGlassCardView alloc] initWithFrame:NSZeroRect];
    self.inspectorCard.translatesAutoresizingMaskIntoConstraints = NO;
    self.inspectorCard.cornerRadius = 15.0;
    self.inspectorCard.hidden = YES;
    [root addSubview:self.inspectorCard];

    self.inspectorTitle = [NSTextField labelWithString:@""];
    self.inspectorTitle.translatesAutoresizingMaskIntoConstraints = NO;
    self.inspectorTitle.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
    self.inspectorTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.inspectorCard addSubview:self.inspectorTitle];

    self.inspectorMeta = [NSTextField labelWithString:@""];
    self.inspectorMeta.translatesAutoresizingMaskIntoConstraints = NO;
    self.inspectorMeta.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightRegular];
    self.inspectorMeta.textColor = [NSColor secondaryLabelColor];
    self.inspectorMeta.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.inspectorCard addSubview:self.inspectorMeta];

    self.inspectorReleaseBtn = [UpGlassButton buttonWithTitle:@"Релиз" symbolName:@"safari" style:UpGlassButtonStyleSecondary target:self action:@selector(inspectorOpenRelease:)];
    self.inspectorGithubBtn  = [UpGlassButton buttonWithTitle:@"GitHub…" symbolName:@"chevron.left.forwardslash.chevron.right" style:UpGlassButtonStyleSecondary target:self action:@selector(inspectorSetGithub:)];
    self.inspectorFinderBtn  = [UpGlassButton buttonWithTitle:@"Finder" symbolName:@"folder" style:UpGlassButtonStyleSecondary target:self action:@selector(inspectorRevealFinder:)];
    self.inspectorIgnoreBtn  = [UpGlassButton buttonWithTitle:@"Скрыть" symbolName:@"eye.slash" style:UpGlassButtonStyleSecondary target:self action:@selector(inspectorToggleIgnore:)];

    for (UpGlassButton *b in @[self.inspectorReleaseBtn, self.inspectorGithubBtn, self.inspectorFinderBtn, self.inspectorIgnoreBtn]) {
        b.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
        b.glassCornerRadius = 8.0;
        [b.heightAnchor constraintEqualToConstant:24.0].active = YES;
        [self.inspectorCard addSubview:b];
    }

    NSScrollView *notesScroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    notesScroll.translatesAutoresizingMaskIntoConstraints = NO;
    notesScroll.hasVerticalScroller = YES;
    notesScroll.autohidesScrollers = YES;
    notesScroll.drawsBackground = NO;
    notesScroll.borderType = NSNoBorder;

    self.inspectorNotes = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 600, 70)];
    self.inspectorNotes.editable = NO;
    self.inspectorNotes.selectable = YES;
    self.inspectorNotes.drawsBackground = NO;
    self.inspectorNotes.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
    self.inspectorNotes.textColor = [NSColor secondaryLabelColor];
    self.inspectorNotes.textContainerInset = NSMakeSize(0, 2);
    self.inspectorNotes.autoresizingMask = NSViewWidthSizable;
    notesScroll.documentView = self.inspectorNotes;
    [self.inspectorCard addSubview:notesScroll];

    // 7. Footer Bar
    self.footerLeft = [NSTextField labelWithString:@"Загрузка списка приложений…"];
    self.footerLeft.translatesAutoresizingMaskIntoConstraints = NO;
    self.footerLeft.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
    self.footerLeft.textColor = [NSColor secondaryLabelColor];
    self.footerLeft.lineBreakMode = NSLineBreakByTruncatingTail;
    [root addSubview:self.footerLeft];

    self.footerRight = [NSTextField labelWithString:[NSString stringWithFormat:@"UpMac v%s (%s) · Sparkle · Cask · GitHub", UPMAC_VERSION, UPMAC_BUILD]];
    self.footerRight.translatesAutoresizingMaskIntoConstraints = NO;
    self.footerRight.font = [NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightRegular];
    self.footerRight.textColor = [NSColor tertiaryLabelColor];
    self.footerRight.alignment = NSTextAlignmentRight;
    [root addSubview:self.footerRight];

    self.toastHeight = [self.toastBanner.heightAnchor constraintEqualToConstant:0];
    self.inspectorHeight = [self.inspectorCard.heightAnchor constraintEqualToConstant:0];

    NSLayoutConstraint *searchPreferredW = [self.searchView.widthAnchor constraintEqualToConstant:260];
    searchPreferredW.priority = NSLayoutPriorityDefaultHigh;

    NSLayoutConstraint *progressBoxPreferredW = [progressBox.widthAnchor constraintEqualToConstant:190];
    progressBoxPreferredW.priority = NSLayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        // Header
        [titleLabel.topAnchor constraintEqualToAnchor:root.topAnchor constant:13],
        [titleLabel.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:82],

        [self.headerStatusPill.centerYAnchor constraintEqualToAnchor:titleLabel.centerYAnchor],
        [self.headerStatusPill.leadingAnchor constraintEqualToAnchor:titleLabel.trailingAnchor constant:10],

        [self.settingsButton.centerYAnchor constraintEqualToAnchor:titleLabel.centerYAnchor],
        [self.settingsButton.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],

        [self.themeButton.centerYAnchor constraintEqualToAnchor:titleLabel.centerYAnchor],
        [self.themeButton.trailingAnchor constraintEqualToAnchor:self.settingsButton.leadingAnchor constant:-6],

        [self.checkButton.centerYAnchor constraintEqualToAnchor:titleLabel.centerYAnchor],
        [self.checkButton.trailingAnchor constraintEqualToAnchor:self.themeButton.leadingAnchor constant:-8],

        [self.updateAllButton.centerYAnchor constraintEqualToAnchor:titleLabel.centerYAnchor],
        [self.updateAllButton.trailingAnchor constraintEqualToAnchor:self.checkButton.leadingAnchor constant:-8],

        // Summary Card
        [summaryCard.topAnchor constraintEqualToAnchor:titleLabel.bottomAnchor constant:14],
        [summaryCard.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
        [summaryCard.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
        [summaryCard.heightAnchor constraintEqualToConstant:66],

        [statsStack.leadingAnchor constraintEqualToAnchor:summaryCard.leadingAnchor constant:10],
        [statsStack.centerYAnchor constraintEqualToAnchor:summaryCard.centerYAnchor],

        [progressBox.leadingAnchor constraintGreaterThanOrEqualToAnchor:statsStack.trailingAnchor constant:14],
        [progressBox.trailingAnchor constraintEqualToAnchor:summaryCard.trailingAnchor constant:-16],
        [progressBox.centerYAnchor constraintEqualToAnchor:summaryCard.centerYAnchor],
        [progressBox.widthAnchor constraintLessThanOrEqualToConstant:220],
        progressBoxPreferredW,

        [self.progressLabel.topAnchor constraintEqualToAnchor:progressBox.topAnchor],
        [self.progressLabel.leadingAnchor constraintEqualToAnchor:progressBox.leadingAnchor],
        [self.progressLabel.trailingAnchor constraintEqualToAnchor:progressBox.trailingAnchor],

        [self.progressBar.topAnchor constraintEqualToAnchor:self.progressLabel.bottomAnchor constant:6],
        [self.progressBar.leadingAnchor constraintEqualToAnchor:progressBox.leadingAnchor],
        [self.progressBar.trailingAnchor constraintEqualToAnchor:progressBox.trailingAnchor],
        [self.progressBar.bottomAnchor constraintEqualToAnchor:progressBox.bottomAnchor],

        // Filter & Search
        [self.filterTabs.topAnchor constraintEqualToAnchor:summaryCard.bottomAnchor constant:12],
        [self.filterTabs.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],

        [self.searchView.centerYAnchor constraintEqualToAnchor:self.filterTabs.centerYAnchor],
        [self.searchView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
        [self.searchView.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.filterTabs.trailingAnchor constant:12],
        [self.searchView.widthAnchor constraintGreaterThanOrEqualToConstant:175],
        searchPreferredW,

        // Toast Banner
        [self.toastBanner.topAnchor constraintEqualToAnchor:self.filterTabs.bottomAnchor constant:8],
        [self.toastBanner.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
        [self.toastBanner.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
        self.toastHeight,

        [self.toastIconView.leadingAnchor constraintEqualToAnchor:self.toastBanner.leadingAnchor constant:12],
        [self.toastIconView.centerYAnchor constraintEqualToAnchor:self.toastBanner.centerYAnchor],
        [self.toastIconView.widthAnchor constraintEqualToConstant:17],
        [self.toastIconView.heightAnchor constraintEqualToConstant:17],

        [self.toastLabel.leadingAnchor constraintEqualToAnchor:self.toastIconView.trailingAnchor constant:8],
        [self.toastLabel.centerYAnchor constraintEqualToAnchor:self.toastBanner.centerYAnchor],
        [self.toastLabel.trailingAnchor constraintLessThanOrEqualToAnchor:toastClose.leadingAnchor constant:-8],

        [toastClose.trailingAnchor constraintEqualToAnchor:self.toastBanner.trailingAnchor constant:-10],
        [toastClose.centerYAnchor constraintEqualToAnchor:self.toastBanner.centerYAnchor],
        [toastClose.widthAnchor constraintEqualToConstant:16],
        [toastClose.heightAnchor constraintEqualToConstant:16],

        // Table Container (exact concentric 4pt inset on all 4 edges -> 16 - 4 = 12pt radius)
        [tableContainer.topAnchor constraintEqualToAnchor:self.toastBanner.bottomAnchor constant:8],
        [tableContainer.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
        [tableContainer.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],

        [scrollView.topAnchor constraintEqualToAnchor:tableContainer.topAnchor constant:4],
        [scrollView.bottomAnchor constraintEqualToAnchor:tableContainer.bottomAnchor constant:-4],
        [scrollView.leadingAnchor constraintEqualToAnchor:tableContainer.leadingAnchor constant:4],
        [scrollView.trailingAnchor constraintEqualToAnchor:tableContainer.trailingAnchor constant:-4],

        // Empty State Stack
        [self.emptyStateView.centerXAnchor constraintEqualToAnchor:tableContainer.centerXAnchor],
        [self.emptyStateView.centerYAnchor constraintEqualToAnchor:tableContainer.centerYAnchor],
        [self.emptyStateView.widthAnchor constraintLessThanOrEqualToAnchor:tableContainer.widthAnchor constant:-40],

        [self.emptyIconWell.topAnchor constraintEqualToAnchor:self.emptyStateView.topAnchor],
        [self.emptyIconWell.centerXAnchor constraintEqualToAnchor:self.emptyStateView.centerXAnchor],

        [self.emptyTitleLabel.topAnchor constraintEqualToAnchor:self.emptyIconWell.bottomAnchor constant:12],
        [self.emptyTitleLabel.leadingAnchor constraintEqualToAnchor:self.emptyStateView.leadingAnchor],
        [self.emptyTitleLabel.trailingAnchor constraintEqualToAnchor:self.emptyStateView.trailingAnchor],

        [self.emptyHintLabel.topAnchor constraintEqualToAnchor:self.emptyTitleLabel.bottomAnchor constant:4],
        [self.emptyHintLabel.leadingAnchor constraintEqualToAnchor:self.emptyStateView.leadingAnchor],
        [self.emptyHintLabel.trailingAnchor constraintEqualToAnchor:self.emptyStateView.trailingAnchor],
        [self.emptyHintLabel.bottomAnchor constraintEqualToAnchor:self.emptyStateView.bottomAnchor],

        // Inspector Card
        [self.inspectorCard.topAnchor constraintEqualToAnchor:tableContainer.bottomAnchor constant:10],
        [self.inspectorCard.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:16],
        [self.inspectorCard.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
        self.inspectorHeight,

        [self.inspectorTitle.topAnchor constraintEqualToAnchor:self.inspectorCard.topAnchor constant:11],
        [self.inspectorTitle.leadingAnchor constraintEqualToAnchor:self.inspectorCard.leadingAnchor constant:14],

        [self.inspectorIgnoreBtn.centerYAnchor constraintEqualToAnchor:self.inspectorTitle.centerYAnchor],
        [self.inspectorIgnoreBtn.trailingAnchor constraintEqualToAnchor:self.inspectorCard.trailingAnchor constant:-14],

        [self.inspectorFinderBtn.centerYAnchor constraintEqualToAnchor:self.inspectorTitle.centerYAnchor],
        [self.inspectorFinderBtn.trailingAnchor constraintEqualToAnchor:self.inspectorIgnoreBtn.leadingAnchor constant:-6],

        [self.inspectorGithubBtn.centerYAnchor constraintEqualToAnchor:self.inspectorTitle.centerYAnchor],
        [self.inspectorGithubBtn.trailingAnchor constraintEqualToAnchor:self.inspectorFinderBtn.leadingAnchor constant:-6],

        [self.inspectorReleaseBtn.centerYAnchor constraintEqualToAnchor:self.inspectorTitle.centerYAnchor],
        [self.inspectorReleaseBtn.trailingAnchor constraintEqualToAnchor:self.inspectorGithubBtn.leadingAnchor constant:-6],
        [self.inspectorTitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.inspectorReleaseBtn.leadingAnchor constant:-10],

        [self.inspectorMeta.topAnchor constraintEqualToAnchor:self.inspectorTitle.bottomAnchor constant:4],
        [self.inspectorMeta.leadingAnchor constraintEqualToAnchor:self.inspectorCard.leadingAnchor constant:14],
        [self.inspectorMeta.trailingAnchor constraintEqualToAnchor:self.inspectorCard.trailingAnchor constant:-14],

        [notesScroll.topAnchor constraintEqualToAnchor:self.inspectorMeta.bottomAnchor constant:6],
        [notesScroll.leadingAnchor constraintEqualToAnchor:self.inspectorCard.leadingAnchor constant:14],
        [notesScroll.trailingAnchor constraintEqualToAnchor:self.inspectorCard.trailingAnchor constant:-14],
        [notesScroll.bottomAnchor constraintEqualToAnchor:self.inspectorCard.bottomAnchor constant:-10],

        // Footer
        [self.footerLeft.topAnchor constraintEqualToAnchor:self.inspectorCard.bottomAnchor constant:8],
        [self.footerLeft.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:18],
        [self.footerLeft.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-10],
        [self.footerLeft.trailingAnchor constraintLessThanOrEqualToAnchor:self.footerRight.leadingAnchor constant:-12],

        [self.footerRight.centerYAnchor constraintEqualToAnchor:self.footerLeft.centerYAnchor],
        [self.footerRight.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-18],
    ]];
}

#pragma mark - Motion Helpers (respecting prefers-reduced-motion)

- (void)animateLayoutConstraint:(NSLayoutConstraint *)constraint to:(CGFloat)target completion:(void (^)(void))done {
    if (ReducedMotionEnabled()) {
        constraint.constant = target;
        [self.window.contentView layoutSubtreeIfNeeded];
        if (done) done();
        return;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.22;
        ctx.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.22f :1.0f :0.36f :1.0f];
        constraint.animator.constant = target;
        [self.window.contentView layoutSubtreeIfNeeded];
    } completionHandler:^{
        if (done) done();
    }];
}

- (void)pulseStatusPillIfChanged:(NSString *)sig {
    if ([self.lastPillSignature isEqualToString:sig]) return;
    self.lastPillSignature = sig;
    if (ReducedMotionEnabled()) return;

    CALayer *layer = self.headerStatusPill.layer;
    if (!layer) return;
    CASpringAnimation *anim = [CASpringAnimation animationWithKeyPath:@"transform.scale"];
    anim.fromValue = @(0.94);
    anim.toValue = @(1.0);
    anim.mass = 0.8;
    anim.stiffness = 320.0;
    anim.damping = 24.0;
    anim.duration = anim.settlingDuration;
    [layer addAnimation:anim forKey:@"pillSpring"];
}

#pragma mark - State & Snapshot Handling

- (void)applySnapshot:(CAppSnapshot *)snap notifyNewUpdates:(BOOL)notify {
    if (!snap) return;

    NSMutableArray<UpAppItem *> *list = [NSMutableArray arrayWithCapacity:snap->app_count];
    NSMutableArray<UpAppItem *> *newlyFoundUpdates = [NSMutableArray array];

    for (size_t i = 0; i < snap->app_count; i++) {
        CAppItem *c = &snap->apps[i];
        UpAppItem *item = [[UpAppItem alloc] init];
        item.appId = StrOrEmpty(c->id);
        item.name = StrOrEmpty(c->name);
        item.bundlePath = StrOrEmpty(c->bundle_path);
        item.bundleId = StrOrEmpty(c->bundle_id);
        item.currentVersion = StrOrEmpty(c->current_version);
        item.currentBuild = StrOrEmpty(c->current_build);
        item.latestVersion = StrOrNil(c->latest_version);
        item.latestBuild = StrOrNil(c->latest_build);
        item.status = c->status;
        item.source = c->source;
        item.updateKind = c->update_kind;
        item.downloadUrl = StrOrNil(c->download_url);
        item.releasePageUrl = StrOrNil(c->release_page_url);
        item.githubRepo = StrOrNil(c->github_repo);
        item.caskToken = StrOrNil(c->cask_token);
        item.releaseNotes = StrOrNil(c->release_notes);
        item.sourceDetail = StrOrEmpty(c->source_detail);
        item.statusMessage = StrOrEmpty(c->status_message);
        item.isIgnored = c->is_ignored;
        [list addObject:item];

        if (!item.isIgnored && item.status == UPMAC_STATUS_UPDATE_AVAILABLE && item.latestVersion.length > 0) {
            NSString *key = [NSString stringWithFormat:@"%@@%@", item.appId, item.latestVersion];
            if (![self.notifiedUpdateKeys containsObject:key]) {
                [self.notifiedUpdateKeys addObject:key];
                [newlyFoundUpdates addObject:item];
            }
        }
    }

    self.allApps = list;
    self.appStoreCount = snap->app_store_count;
    self.updatesCount = snap->updates_count;
    self.autoUpdatesCount = snap->auto_updates_count;
    self.upToDateCount = snap->up_to_date_count;
    self.unknownCount = snap->unknown_count;
    self.ignoredCount = snap->ignored_count;
    self.lastCheckEpoch = snap->last_check_epoch;
    self.checkIntervalHours = snap->check_interval_hours;
    self.notifyOnUpdates = snap->notify_on_updates;
    self.includePrereleases = snap->include_prereleases;
    self.themeMode = snap->theme_mode;

    [self updateSummaryViews];
    [self applyFiltersAndReload];

    if (self.updatesCount > 0) {
        NSApp.dockTile.badgeLabel = [NSString stringWithFormat:@"%lu", (unsigned long)self.updatesCount];
    } else {
        NSApp.dockTile.badgeLabel = nil;
    }

    if (notify && newlyFoundUpdates.count > 0) {
        [self sendUpdateNotificationForItems:newlyFoundUpdates];
    }
}

- (void)updateSummaryViews {
    self.tileUpdates.valueLabel.stringValue  = [NSString stringWithFormat:@"%lu", (unsigned long)self.updatesCount];
    self.tileUpToDate.valueLabel.stringValue = [NSString stringWithFormat:@"%lu", (unsigned long)self.upToDateCount];
    self.tileUnknown.valueLabel.stringValue  = [NSString stringWithFormat:@"%lu", (unsigned long)self.unknownCount];
    self.tileAppStore.valueLabel.stringValue = [NSString stringWithFormat:@"%lu", (unsigned long)self.appStoreCount];

    [self.filterTabs setTitle:[NSString stringWithFormat:@"Обновления (%lu)", (unsigned long)self.updatesCount] atIndex:0];
    NSUInteger activeCount = (self.allApps.count >= self.ignoredCount) ? (self.allApps.count - self.ignoredCount) : self.allApps.count;
    [self.filterTabs setTitle:[NSString stringWithFormat:@"Все (%lu)", (unsigned long)activeCount] atIndex:1];
    [self.filterTabs setTitle:[NSString stringWithFormat:@"Без источника (%lu)", (unsigned long)self.unknownCount] atIndex:2];
    [self.filterTabs setTitle:[NSString stringWithFormat:@"Скрытые (%lu)", (unsigned long)self.ignoredCount] atIndex:3];

    if (self.isChecking) {
        [self.headerStatusPill configureWithText:@"Проверка…" tint:[NSColor controlAccentColor] showDot:YES];
        [self pulseStatusPillIfChanged:@"checking"];
    } else if (self.updatesCount > 0) {
        NSString *txt = [NSString stringWithFormat:@"Обновлений: %lu", (unsigned long)self.updatesCount];
        [self.headerStatusPill configureWithText:txt tint:[NSColor controlAccentColor] showDot:YES];
        [self pulseStatusPillIfChanged:txt];
    } else if (self.hasCompletedFirstCheck) {
        [self.headerStatusPill configureWithText:@"Всё актуально" tint:[NSColor systemGreenColor] showDot:YES];
        [self pulseStatusPillIfChanged:@"uptodate"];
    } else {
        [self.headerStatusPill configureWithText:@"Сканирование…" tint:[NSColor secondaryLabelColor] showDot:YES];
    }

    BOOL busyUpdating = self.isUpdatingAll || (self.updatingStages.count > 0);
    if (self.autoUpdatesCount > 0) {
        self.updateAllButton.title = [NSString stringWithFormat:@"Обновить все (%lu)", (unsigned long)self.autoUpdatesCount];
        self.updateAllButton.enabled = (!self.isChecking && !busyUpdating);
    } else {
        self.updateAllButton.title = @"Обновить все";
        self.updateAllButton.enabled = NO;
    }

    self.checkButton.enabled = (!self.isChecking && !busyUpdating);

    if (!self.isChecking && !busyUpdating) {
        self.progressBar.hidden = YES;
        [self.progressBar stopAnimation:nil];
        if (self.lastCheckEpoch > 0) {
            NSDate *dt = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)self.lastCheckEpoch];
            NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
            fmt.dateFormat = @"HH:mm";
            NSString *sched = (self.checkIntervalHours > 0)
                ? [NSString stringWithFormat:@" · каждые %u ч", self.checkIntervalHours]
                : @" · вручную";
            self.progressLabel.stringValue = [NSString stringWithFormat:@"Проверено в %@%@", [fmt stringFromDate:dt], sched];
        }
    }
}

- (void)applyFiltersAndReload {
    NSInteger seg = self.filterTabs.selectedIndex;
    self.tileUpdates.activeState = (seg == 0);
    self.tileUpToDate.activeState = (seg == 1);
    self.tileUnknown.activeState = (seg == 2);

    NSString *query = [self.searchView.query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;

    NSMutableArray<UpAppItem *> *out = [NSMutableArray array];
    for (UpAppItem *item in self.allApps) {
        if (seg == 3) {
            if (!item.isIgnored) continue;
        } else {
            if (item.isIgnored) continue;
            if (seg == 0 && item.status != UPMAC_STATUS_UPDATE_AVAILABLE && self.updatingStages[item.appId] == nil) {
                continue;
            }
            if (seg == 2 && item.status != UPMAC_STATUS_UNKNOWN_SOURCE && item.status != UPMAC_STATUS_CHECK_ERROR) {
                continue;
            }
        }

        if (query.length > 0) {
            BOOL hit = ([item.name.lowercaseString containsString:query] ||
                        [item.bundleId.lowercaseString containsString:query] ||
                        [SourceLabel(item.source).lowercaseString containsString:query] ||
                        [item.sourceDetail.lowercaseString containsString:query]);
            if (!hit) continue;
        }
        [out addObject:item];
    }

    self.filteredApps = out;
    [self.tableView reloadData];

    if (self.selectedAppId) {
        NSInteger foundIdx = -1;
        for (NSUInteger i = 0; i < self.filteredApps.count; i++) {
            if ([self.filteredApps[i].appId isEqualToString:self.selectedAppId]) {
                foundIdx = (NSInteger)i;
                break;
            }
        }
        if (foundIdx >= 0) {
            [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)foundIdx] byExtendingSelection:NO];
        } else {
            self.selectedAppId = nil;
        }
    }
    [self updateInspectorForSelection];

    if (self.filteredApps.count == 0) {
        self.emptyStateView.hidden = NO;
        if (query.length > 0) {
            [self.emptyIconWell updateSymbol:@"magnifyingglass" tint:[NSColor secondaryLabelColor]];
            self.emptyTitleLabel.stringValue = @"Ничего не найдено";
            self.emptyHintLabel.stringValue = @"Попробуйте другой запрос или нажмите Esc для сброса поиска";
        } else if (seg == 0) {
            if (self.hasCompletedFirstCheck) {
                [self.emptyIconWell updateSymbol:@"checkmark.seal.fill" tint:[NSColor systemGreenColor]];
                self.emptyTitleLabel.stringValue = @"Все приложения актуальны";
                self.emptyHintLabel.stringValue = @"Новых версий по Sparkle, Homebrew Cask и GitHub не найдено";
            } else {
                [self.emptyIconWell updateSymbol:@"arrow.triangle.2.circlepath" tint:[NSColor controlAccentColor]];
                self.emptyTitleLabel.stringValue = @"Идёт проверка обновлений…";
                self.emptyHintLabel.stringValue = @"Опрашиваем Sparkle, Homebrew Cask и GitHub Releases";
            }
        } else if (seg == 3) {
            [self.emptyIconWell updateSymbol:@"eye.slash" tint:[NSColor secondaryLabelColor]];
            self.emptyTitleLabel.stringValue = @"Скрытых приложений нет";
            self.emptyHintLabel.stringValue = @"Любую программу можно скрыть через контекстное меню";
        } else {
            [self.emptyIconWell updateSymbol:@"tray" tint:[NSColor secondaryLabelColor]];
            self.emptyTitleLabel.stringValue = @"Список пуст";
            self.emptyHintLabel.stringValue = @"Нет приложений в этой категории";
        }
    } else {
        self.emptyStateView.hidden = YES;
    }
}

#pragma mark - Background Checking & Scheduling

- (void)rescheduleBackgroundTimer {
    [self.scheduleTimer invalidate];
    self.scheduleTimer = nil;
    if (self.checkIntervalHours == 0) return;

    NSTimeInterval secs = (NSTimeInterval)self.checkIntervalHours * 3600.0;
    self.scheduleTimer = [NSTimer scheduledTimerWithTimeInterval:secs
                                                          target:self
                                                        selector:@selector(scheduledCheckFired:)
                                                        userInfo:nil
                                                         repeats:YES];
    self.scheduleTimer.tolerance = MIN(300.0, secs * 0.1);
    [[NSRunLoop mainRunLoop] addTimer:self.scheduleTimer forMode:NSRunLoopCommonModes];
}

- (void)scheduledCheckFired:(NSTimer *)timer {
    if (self.isChecking || self.isUpdatingAll) return;
    [self startCheckForceCatalog:NO silent:YES];
}

- (void)startCheckForceCatalog:(BOOL)forceCatalog silent:(BOOL)silent {
    if (self.isChecking) return;
    self.isChecking = YES;
    self.progressBar.hidden = NO;
    self.progressBar.indeterminate = YES;
    [self.progressBar startAnimation:nil];
    self.progressLabel.stringValue = forceCatalog ? @"Обновление каталога Homebrew Cask…" : @"Проверка обновлений…";
    self.footerLeft.stringValue = @"Идёт проверка источников (Sparkle, Homebrew Cask, GitHub)…";
    [self updateSummaryViews];

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workQueue, ^{
        __strong typeof(self) bgSelf = weakSelf;
        if (!bgSelf) return;
        CAppSnapshot *snap = upmac_check_all(forceCatalog, OnCheckProgress, (__bridge void *)bgSelf);
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                upmac_free_snapshot(snap);
                return;
            }
            BOOL wasFirst = !strongSelf.hasCompletedFirstCheck;
            strongSelf.isChecking = NO;
            strongSelf.hasCompletedFirstCheck = YES;

            [strongSelf applySnapshot:snap notifyNewUpdates:silent];
            upmac_free_snapshot(snap);

            if (wasFirst && strongSelf.updatesCount > 0) {
                [strongSelf.filterTabs selectIndex:0 animated:YES];
                [strongSelf applyFiltersAndReload];
            }

            strongSelf.footerLeft.stringValue = [NSString stringWithFormat:
                @"Проверено сторонних приложений: %lu (обновлений: %lu)",
                (unsigned long)strongSelf.allApps.count,
                (unsigned long)strongSelf.updatesCount];
        });
    });
}

#pragma mark - Actions & Settings

- (void)checkClicked:(id)sender {
    NSEventModifierFlags flags = [NSEvent modifierFlags];
    BOOL force = (flags & NSEventModifierFlagOption) != 0;
    [self startCheckForceCatalog:force silent:NO];
}

- (void)forceRefreshCatalog:(id)sender {
    [self startCheckForceCatalog:YES silent:NO];
}

- (void)cycleThemeClicked:(id)sender {
    uint32_t next = (self.themeMode + 1) % 3;
    [self applyThemeMode:next];
    [self saveCurrentSettings];
}

- (void)showSettingsMenu:(id)sender {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Настройки"];

    NSMenuItem *themeHdr = [[NSMenuItem alloc] initWithTitle:@"Тема оформления" action:nil keyEquivalent:@""];
    themeHdr.enabled = NO;
    [menu addItem:themeHdr];

    NSArray<NSArray *> *themes = @[
        @[@0, @"Системная"],
        @[@1, @"Светлая"],
        @[@2, @"Тёмная"],
    ];
    for (NSArray *pair in themes) {
        uint32_t m = [pair[0] unsignedIntValue];
        NSMenuItem *ti = [[NSMenuItem alloc] initWithTitle:pair[1] action:@selector(selectTheme:) keyEquivalent:@""];
        ti.target = self;
        ti.tag = (NSInteger)m;
        ti.state = (self.themeMode == m) ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:ti];
    }

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *hdr = [[NSMenuItem alloc] initWithTitle:@"Фоновая проверка обновлений" action:nil keyEquivalent:@""];
    hdr.enabled = NO;
    [menu addItem:hdr];

    NSArray<NSArray *> *intervals = @[
        @[@1,  @"Каждый час"],
        @[@6,  @"Каждые 6 часов"],
        @[@12, @"Каждые 12 часов"],
        @[@24, @"Раз в день"],
        @[@0,  @"Только вручную"],
    ];
    for (NSArray *pair in intervals) {
        uint32_t hrs = [pair[0] unsignedIntValue];
        NSMenuItem *mi = [[NSMenuItem alloc] initWithTitle:pair[1] action:@selector(selectInterval:) keyEquivalent:@""];
        mi.target = self;
        mi.tag = (NSInteger)hrs;
        mi.state = (self.checkIntervalHours == hrs) ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:mi];
    }

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *notif = [[NSMenuItem alloc] initWithTitle:@"Уведомления о новых обновлениях" action:@selector(toggleNotify:) keyEquivalent:@""];
    notif.target = self;
    notif.state = self.notifyOnUpdates ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:notif];

    NSMenuItem *pre = [[NSMenuItem alloc] initWithTitle:@"Включать бета-версии (pre-release)" action:@selector(togglePrereleases:) keyEquivalent:@""];
    pre.target = self;
    pre.state = self.includePrereleases ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:pre];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *cat = [[NSMenuItem alloc] initWithTitle:@"Сбросить кэш Homebrew Cask и проверить" action:@selector(forceRefreshCatalog:) keyEquivalent:@""];
    cat.target = self;
    [menu addItem:cat];

    NSMenuItem *cfg = [[NSMenuItem alloc] initWithTitle:@"Открыть config.json…" action:@selector(openConfigFile:) keyEquivalent:@""];
    cfg.target = self;
    [menu addItem:cfg];

    self.settingsButton.hovered = NO;
    [self.settingsButton setNeedsDisplay:YES];
    NSButton *btn = self.settingsButton;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, btn.bounds.size.height + 4) inView:btn];
}

- (void)saveCurrentSettings {
    CActionResult res = upmac_set_settings(self.checkIntervalHours, self.notifyOnUpdates, self.includePrereleases, self.themeMode);
    upmac_free_string(res.message);
}

- (void)selectTheme:(NSMenuItem *)item {
    [self applyThemeMode:(uint32_t)item.tag];
    [self saveCurrentSettings];
}

- (void)selectInterval:(NSMenuItem *)item {
    self.checkIntervalHours = (uint32_t)item.tag;
    [self saveCurrentSettings];
    [self rescheduleBackgroundTimer];
    [self updateSummaryViews];
}

- (void)toggleNotify:(NSMenuItem *)item {
    self.notifyOnUpdates = !self.notifyOnUpdates;
    [self saveCurrentSettings];
}

- (void)togglePrereleases:(NSMenuItem *)item {
    self.includePrereleases = !self.includePrereleases;
    [self saveCurrentSettings];
    [self startCheckForceCatalog:NO silent:NO];
}

- (void)openConfigFile:(id)sender {
    char *p = upmac_config_path();
    NSString *path = StrOrEmpty(p);
    upmac_free_string(p);
    if (path.length > 0) {
        [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:path]];
    }
}

#pragma mark - Toast Banner

- (void)showToast:(NSString *)text isError:(BOOL)isError {
    self.toastGen += 1;
    NSInteger myGen = self.toastGen;
    NSString *cleanText = text;
    if ([cleanText hasPrefix:@"✓ "]) cleanText = [cleanText substringFromIndex:2];
    if ([cleanText hasPrefix:@"✗ "]) cleanText = [cleanText substringFromIndex:2];

    NSColor *statusColor = isError ? [NSColor systemRedColor] : [NSColor systemGreenColor];
    NSString *sym = isError ? @"exclamationmark.triangle.fill" : @"checkmark.circle.fill";
    NSImage *icon = [NSImage imageWithSystemSymbolName:sym accessibilityDescription:(isError ? @"Ошибка" : @"Успешно")];
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:14.0 weight:NSFontWeightSemibold];
    self.toastIconView.image = [icon imageWithSymbolConfiguration:cfg];
    self.toastIconView.contentTintColor = statusColor;

    self.toastLabel.stringValue = cleanText;
    self.toastLabel.textColor = [NSColor labelColor];
    self.toastBanner.tintColor = statusColor; /* Only tints the crisp outer hairline border; fill stays clean high-contrast neutral glass */
    self.toastBanner.hidden = NO;
    [self animateLayoutConstraint:self.toastHeight to:36.0 completion:nil];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((isError ? 8.0 : 5.0) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.toastGen == myGen) {
            [self hideToast];
        }
    });
}

- (void)hideToast {
    [self animateLayoutConstraint:self.toastHeight to:0.0 completion:^{
        if (self.toastHeight.constant == 0.0) {
            self.toastBanner.hidden = YES;
        }
    }];
}

#pragma mark - Updating Single / All Apps

- (NSString *)appNameForId:(NSString *)appId {
    for (UpAppItem *a in self.allApps) {
        if ([a.appId isEqualToString:appId]) return a.name;
    }
    return appId;
}

- (UpAppItem *)appItemForId:(NSString *)appId {
    for (UpAppItem *a in self.allApps) {
        if ([a.appId isEqualToString:appId]) return a;
    }
    return nil;
}

- (void)reloadRowForAppId:(NSString *)appId {
    for (NSUInteger i = 0; i < self.filteredApps.count; i++) {
        if ([self.filteredApps[i].appId isEqualToString:appId]) {
            [self.tableView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:i]
                                      columnIndexes:[NSIndexSet indexSetWithIndex:0]];
            return;
        }
    }
}

- (void)rowActionClicked:(NSButton *)sender {
    NSInteger row = [self.tableView rowForView:sender];
    if (row < 0 || (NSUInteger)row >= self.filteredApps.count) return;
    UpAppItem *item = self.filteredApps[(NSUInteger)row];
    [self triggerUpdateForAppId:item.appId completion:nil];
}

- (void)triggerUpdateForAppId:(NSString *)appId completion:(void (^)(BOOL ok))completion {
    if (!appId || self.updatingStages[appId] != nil) {
        if (completion) completion(NO);
        return;
    }
    self.updatingStages[appId] = @"Подготовка…";
    [self updateSummaryViews];
    [self reloadRowForAppId:appId];

    NSString *idCopy = [appId copy];
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workQueue, ^{
        __strong typeof(self) bgSelf = weakSelf;
        if (!bgSelf) return;
        StageCtx ctx = {
            .delegate_ptr = (__bridge void *)bgSelf,
            .app_id_ptr = (__bridge const void *)idCopy
        };
        CActionResult res = upmac_update_app(idCopy.UTF8String, OnUpdateStage, &ctx);
        NSString *msg = StrOrEmpty(res.message);
        BOOL ok = res.ok;
        upmac_free_string(res.message);

        CAppSnapshot *snap = upmac_get_snapshot();
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(self) strongSelf = weakSelf;
            if (!strongSelf) {
                upmac_free_snapshot(snap);
                return;
            }
            [strongSelf.updatingStages removeObjectForKey:idCopy];
            [strongSelf.updatingPercents removeObjectForKey:idCopy];
            [strongSelf applySnapshot:snap notifyNewUpdates:NO];
            upmac_free_snapshot(snap);

            [strongSelf showToast:(ok ? [NSString stringWithFormat:@"✓ %@", msg] : [NSString stringWithFormat:@"✗ %@", msg])
                          isError:!ok];
            strongSelf.footerLeft.stringValue = msg;
            if (completion) completion(ok);
        });
    });
}

- (void)updateAllClicked:(id)sender {
    if (self.isChecking || self.isUpdatingAll) return;

    NSMutableArray<NSString *> *queue = [NSMutableArray array];
    for (UpAppItem *item in self.allApps) {
        if (!item.isIgnored &&
            item.status == UPMAC_STATUS_UPDATE_AVAILABLE &&
            (item.updateKind == UPMAC_KIND_DIRECT_ARCHIVE || item.updateKind == UPMAC_KIND_BREW_UPGRADE)) {
            [queue addObject:item.appId];
        }
    }
    if (queue.count == 0) return;

    self.isUpdatingAll = YES;
    [self updateSummaryViews];
    [self runUpdateQueue:queue index:0 okCount:0 failCount:0];
}

- (void)runUpdateQueue:(NSArray<NSString *> *)queue
                 index:(NSUInteger)idx
               okCount:(NSUInteger)okCount
             failCount:(NSUInteger)failCount {
    if (idx >= queue.count) {
        self.isUpdatingAll = NO;
        [self updateSummaryViews];
        NSString *summary = (failCount == 0)
            ? [NSString stringWithFormat:@"✓ Обновлено приложений: %lu", (unsigned long)okCount]
            : [NSString stringWithFormat:@"Обновлено: %lu, с ошибками: %lu", (unsigned long)okCount, (unsigned long)failCount];
        [self showToast:summary isError:(failCount > 0)];
        self.footerLeft.stringValue = summary;
        return;
    }

    NSString *appId = queue[idx];
    self.footerLeft.stringValue = [NSString stringWithFormat:@"Обновление %lu/%lu: %@…",
        (unsigned long)(idx + 1), (unsigned long)queue.count, [self appNameForId:appId]];

    __weak typeof(self) weakSelf = self;
    [self triggerUpdateForAppId:appId completion:^(BOOL ok) {
        [weakSelf runUpdateQueue:queue
                           index:idx + 1
                         okCount:okCount + (ok ? 1 : 0)
                       failCount:failCount + (ok ? 0 : 1)];
    }];
}

#pragma mark - Inspector Panel

- (UpAppItem *)selectedAppItem {
    if (!self.selectedAppId) return nil;
    return [self appItemForId:self.selectedAppId];
}

- (void)updateInspectorForSelection {
    UpAppItem *item = [self selectedAppItem];
    if (!item) {
        [self animateLayoutConstraint:self.inspectorHeight to:0.0 completion:^{
            if (self.inspectorHeight.constant == 0.0) {
                self.inspectorCard.hidden = YES;
            }
        }];
        return;
    }

    self.inspectorCard.hidden = NO;
    [self animateLayoutConstraint:self.inspectorHeight to:138.0 completion:nil];

    self.inspectorTitle.stringValue = [NSString stringWithFormat:@"%@  —  %@",
        item.name, item.bundleId.length > 0 ? item.bundleId : item.bundlePath];

    NSString *curV = item.currentVersion.length > 0 ? item.currentVersion : @"—";
    if (item.currentBuild.length > 0 && ![item.currentBuild isEqualToString:curV]) {
        curV = [NSString stringWithFormat:@"%@ (%@)", curV, item.currentBuild];
    }
    NSString *verPart = curV;
    if (item.latestVersion.length > 0) {
        verPart = [NSString stringWithFormat:@"%@  →  %@", curV, item.latestVersion];
    }
    NSString *srcPart = item.sourceDetail.length > 0 ? item.sourceDetail : @"источник не определён";
    self.inspectorMeta.stringValue = [NSString stringWithFormat:@"Версия: %@   ·   Источник: %@   ·   %@",
        verPart, srcPart, item.bundlePath];

    self.inspectorReleaseBtn.enabled = (item.releasePageUrl.length > 0 || item.downloadUrl.length > 0);
    self.inspectorGithubBtn.enabled = (item.appId.length > 0);
    self.inspectorIgnoreBtn.title = item.isIgnored ? @"Вернуть" : @"Скрыть";
    self.inspectorIgnoreBtn.enabled = (item.appId.length > 0);

    if (item.releaseNotes.length > 0) {
        self.inspectorNotes.string = item.releaseNotes;
    } else if (item.statusMessage.length > 0) {
        self.inspectorNotes.string = item.statusMessage;
    } else if (item.status == UPMAC_STATUS_UNKNOWN_SOURCE) {
        self.inspectorNotes.string = @"Источник обновлений не обнаружен автоматически. Вы можете указать GitHub-репозиторий (owner/repo) кнопкой «GitHub…» справа.";
    } else {
        self.inspectorNotes.string = @"Описание изменений (Release Notes) для этой версии не предоставлено.";
    }
}

- (void)inspectorOpenRelease:(id)sender {
    UpAppItem *item = [self selectedAppItem];
    if (!item) return;
    NSString *u = item.releasePageUrl ?: item.downloadUrl;
    if (u.length > 0) {
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:u]];
    }
}

- (void)inspectorRevealFinder:(id)sender {
    UpAppItem *item = [self selectedAppItem];
    if (!item || item.bundlePath.length == 0) return;
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:item.bundlePath]]];
}

- (void)inspectorToggleIgnore:(id)sender {
    UpAppItem *item = [self selectedAppItem];
    if (!item || item.appId.length == 0) return;
    [self setIgnored:!item.isIgnored forBundleId:item.appId];
}

- (void)inspectorSetGithub:(id)sender {
    UpAppItem *item = [self selectedAppItem];
    if (!item || item.appId.length == 0) return;
    [self promptGithubRepoForItem:item];
}

- (void)setIgnored:(BOOL)ignored forBundleId:(NSString *)bundleId {
    CActionResult res = upmac_set_ignored(bundleId.UTF8String, ignored);
    NSString *msg = StrOrEmpty(res.message);
    BOOL ok = res.ok;
    upmac_free_string(res.message);

    CAppSnapshot *snap = upmac_get_snapshot();
    [self applySnapshot:snap notifyNewUpdates:NO];
    upmac_free_snapshot(snap);
    [self showToast:msg isError:!ok];
}

- (void)promptGithubRepoForItem:(UpAppItem *)item {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"GitHub-репозиторий для %@", item.name];
    alert.informativeText = @"Укажите репозиторий в формате owner/repo (например, iina/iina) или оставьте пустым для сброса:";
    [alert addButtonWithTitle:@"Сохранить и проверить"];
    [alert addButtonWithTitle:@"Отмена"];

    NSTextField *input = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 24)];
    input.placeholderString = @"owner/repo";
    input.stringValue = item.githubRepo ?: @"";
    alert.accessoryView = input;

    [alert.window setInitialFirstResponder:input];
    if ([alert runModal] == NSAlertFirstButtonReturn) {
        CActionResult res = upmac_set_custom_github(item.appId.UTF8String, input.stringValue.UTF8String);
        NSString *msg = StrOrEmpty(res.message);
        BOOL ok = res.ok;
        upmac_free_string(res.message);
        [self showToast:msg isError:!ok];
        if (ok) {
            [self startCheckForceCatalog:NO silent:NO];
        }
    }
}

#pragma mark - Context Menu

- (UpAppItem *)contextMenuTargetItem {
    NSInteger row = self.tableView.clickedRow;
    if (row < 0) row = self.tableView.selectedRow;
    if (row < 0 || (NSUInteger)row >= self.filteredApps.count) return nil;
    return self.filteredApps[(NSUInteger)row];
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    UpAppItem *item = [self contextMenuTargetItem];
    if (!item) return;

    if (item.status == UPMAC_STATUS_UPDATE_AVAILABLE) {
        NSString *t = (item.updateKind == UPMAC_KIND_EXTERNAL_PAGE)
            ? @"Открыть страницу загрузки"
            : [NSString stringWithFormat:@"Обновить до %@", item.latestVersion ?: @""];
        NSMenuItem *upd = [[NSMenuItem alloc] initWithTitle:t action:@selector(ctxUpdate:) keyEquivalent:@""];
        upd.target = self;
        [menu addItem:upd];
    }
    if (item.releasePageUrl.length > 0 || item.downloadUrl.length > 0) {
        NSMenuItem *rel = [[NSMenuItem alloc] initWithTitle:@"Открыть страницу релиза" action:@selector(ctxOpenRelease:) keyEquivalent:@""];
        rel.target = self;
        [menu addItem:rel];
    }

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *launch = [[NSMenuItem alloc] initWithTitle:@"Открыть приложение" action:@selector(ctxLaunchApp:) keyEquivalent:@""];
    launch.target = self;
    [menu addItem:launch];

    NSMenuItem *finder = [[NSMenuItem alloc] initWithTitle:@"Показать в Finder" action:@selector(ctxRevealFinder:) keyEquivalent:@""];
    finder.target = self;
    [menu addItem:finder];

    if (item.appId.length > 0) {
        [menu addItem:[NSMenuItem separatorItem]];

        NSMenuItem *gh = [[NSMenuItem alloc] initWithTitle:@"Задать GitHub-репозиторий…" action:@selector(ctxSetGithub:) keyEquivalent:@""];
        gh.target = self;
        [menu addItem:gh];

        if (item.bundleId.length > 0) {
            NSMenuItem *cp = [[NSMenuItem alloc] initWithTitle:@"Скопировать Bundle ID" action:@selector(ctxCopyBundleId:) keyEquivalent:@""];
            cp.target = self;
            [menu addItem:cp];
        }

        NSMenuItem *ign = [[NSMenuItem alloc] initWithTitle:(item.isIgnored ? @"Вернуть в список" : @"Скрыть из списка")
                                                     action:@selector(ctxToggleIgnore:)
                                              keyEquivalent:@""];
        ign.target = self;
        [menu addItem:ign];
    }
}

- (void)ctxUpdate:(id)sender {
    UpAppItem *item = [self contextMenuTargetItem];
    if (item) [self triggerUpdateForAppId:item.appId completion:nil];
}

- (void)ctxOpenRelease:(id)sender {
    UpAppItem *item = [self contextMenuTargetItem];
    if (!item) return;
    NSString *u = item.releasePageUrl ?: item.downloadUrl;
    if (u.length > 0) [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:u]];
}

- (void)ctxLaunchApp:(id)sender {
    UpAppItem *item = [self contextMenuTargetItem];
    if (item.bundlePath.length > 0) {
        [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:item.bundlePath]];
    }
}

- (void)ctxRevealFinder:(id)sender {
    UpAppItem *item = [self contextMenuTargetItem];
    if (item.bundlePath.length > 0) {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:item.bundlePath]]];
    }
}

- (void)ctxSetGithub:(id)sender {
    UpAppItem *item = [self contextMenuTargetItem];
    if (item) [self promptGithubRepoForItem:item];
}

- (void)ctxCopyBundleId:(id)sender {
    UpAppItem *item = [self contextMenuTargetItem];
    if (item.bundleId.length > 0) {
        NSPasteboard *pb = [NSPasteboard generalPasteboard];
        [pb clearContents];
        [pb setString:item.bundleId forType:NSPasteboardTypeString];
        [self showToast:[NSString stringWithFormat:@"Скопировано: %@", item.bundleId] isError:NO];
    }
}

- (void)ctxToggleIgnore:(id)sender {
    UpAppItem *item = [self contextMenuTargetItem];
    if (item) [self setIgnored:!item.isIgnored forBundleId:item.appId];
}

#pragma mark - NSTableViewDataSource & Delegate

- (void)tableWillScroll:(NSNotification *)note {
    [self.tableView clearHover];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)self.filteredApps.count;
}

- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
    UpAppRowView *rv = [tableView makeViewWithIdentifier:@"AppRow" owner:self];
    if (!rv) {
        rv = [[UpAppRowView alloc] initWithFrame:NSZeroRect];
        rv.identifier = @"AppRow";
    }
    rv.hovered = (row == self.tableView.hoveredRowIndex);
    rv.showBottomSeparator = ((NSUInteger)(row + 1) < self.filteredApps.count);
    return rv;
}

- (NSImage *)iconForBundlePath:(NSString *)path {
    if (path.length == 0) return nil;
    NSImage *cached = [self.iconCache objectForKey:path];
    if (cached) return cached;
    NSImage *img = [[NSWorkspace sharedWorkspace] iconForFile:path];
    if (img) {
        img.size = NSMakeSize(34, 34);
        [self.iconCache setObject:img forKey:path];
    }
    return img;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (row < 0 || (NSUInteger)row >= self.filteredApps.count) return nil;
    UpAppItem *item = self.filteredApps[(NSUInteger)row];

    UpAppCellView *cell = [tableView makeViewWithIdentifier:@"AppCell" owner:self];
    if (!cell) {
        cell = [[UpAppCellView alloc] initWithFrame:NSMakeRect(0, 0, tableView.bounds.size.width, 54)];
        cell.identifier = @"AppCell";
        cell.actionButton.target = self;
        cell.actionButton.action = @selector(rowActionClicked:);
    }

    cell.boundAppId = item.appId;
    cell.appIconView.image = [self iconForBundlePath:item.bundlePath];
    cell.nameLabel.stringValue = item.name;

    NSString *srcText = SourceLabel(item.source);
    if (srcText.length > 0) {
        cell.sourcePill.hidden = NO;
        [cell.sourcePill configureWithText:srcText tint:SourceColor(item.source) showDot:YES];
    } else {
        cell.sourcePill.hidden = YES;
        [cell.sourcePill configureWithText:@"" tint:[NSColor clearColor] showDot:NO];
    }

    NSString *locTag = [item.bundlePath hasPrefix:@"/Applications/"] ? @"" : @"~/Applications · ";
    if (item.status == UPMAC_STATUS_CHECK_ERROR && item.statusMessage.length > 0) {
        cell.subtitleLabel.stringValue = item.statusMessage;
        cell.subtitleLabel.textColor = [NSColor systemOrangeColor];
    } else {
        cell.subtitleLabel.stringValue = [NSString stringWithFormat:@"%@%@", locTag, item.bundleId.length > 0 ? item.bundleId : item.bundlePath];
        cell.subtitleLabel.textColor = [NSColor secondaryLabelColor];
    }

    NSString *activeStage = self.updatingStages[item.appId];
    NSString *curV = item.currentVersion.length > 0 ? item.currentVersion : @"—";

    if (activeStage != nil) {
        cell.versionLabel.font = [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightMedium];
        cell.versionLabel.stringValue = item.latestVersion.length > 0
            ? [NSString stringWithFormat:@"%@ → %@", curV, item.latestVersion]
            : curV;
        cell.versionLabel.textColor = [NSColor controlAccentColor];
        cell.metaStatusLabel.stringValue = activeStage;
        cell.metaStatusLabel.textColor = [NSColor controlAccentColor];

        cell.actionButton.hidden = YES;
        cell.doneCheckView.hidden = YES;
        NSNumber *pctNum = self.updatingPercents[item.appId];
        if (pctNum != nil) {
            [cell.rowSpinner stopAnimation:nil];
            cell.rowProgressBar.hidden = NO;
            cell.rowProgressBar.doubleValue = pctNum.doubleValue;
        } else {
            cell.rowProgressBar.hidden = YES;
            [cell.rowSpinner startAnimation:nil];
        }
    } else if (item.status == UPMAC_STATUS_UPDATE_AVAILABLE) {
        NSMutableParagraphStyle *verPS = [[NSMutableParagraphStyle alloc] init];
        verPS.alignment = NSTextAlignmentRight;
        verPS.lineBreakMode = NSLineBreakByTruncatingHead;

        NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] init];
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:curV
                                                                     attributes:@{
                                                                         NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightRegular],
                                                                         NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                                                                         NSParagraphStyleAttributeName: verPS
                                                                     }]];
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:@"  →  "
                                                                     attributes:@{
                                                                         NSFontAttributeName: [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular],
                                                                         NSForegroundColorAttributeName: [NSColor tertiaryLabelColor],
                                                                         NSParagraphStyleAttributeName: verPS
                                                                     }]];
        [attr appendAttributedString:[[NSAttributedString alloc] initWithString:(item.latestVersion ?: @"?")
                                                                     attributes:@{
                                                                         NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightBold],
                                                                         NSForegroundColorAttributeName: [NSColor controlAccentColor],
                                                                         NSParagraphStyleAttributeName: verPS
                                                                     }]];
        cell.versionLabel.attributedStringValue = attr;
        cell.metaStatusLabel.stringValue = KindSubtitle(item.updateKind);
        cell.metaStatusLabel.textColor = [NSColor secondaryLabelColor];

        [cell.rowSpinner stopAnimation:nil];
        cell.rowProgressBar.hidden = YES;
        cell.doneCheckView.hidden = YES;
        cell.actionButton.hidden = NO;
        cell.actionButton.enabled = !self.isUpdatingAll;

        if (item.updateKind == UPMAC_KIND_DIRECT_ARCHIVE || item.updateKind == UPMAC_KIND_BREW_UPGRADE) {
            // Apple HIG Button Prominence: keep ONE primary solid blue CTA in the header ("Обновить все");
            // per-row action buttons stay calm, crisp secondary glass controls.
            cell.actionButton.title = @"Обновить";
            cell.actionButton.glassStyle = UpGlassButtonStyleSecondary;
        } else if (item.updateKind == UPMAC_KIND_PKG_INSTALLER) {
            cell.actionButton.title = @"Установщик";
            cell.actionButton.glassStyle = UpGlassButtonStyleSecondary;
        } else {
            cell.actionButton.title = @"Скачать";
            cell.actionButton.glassStyle = UpGlassButtonStyleSecondary;
        }
    } else if (item.status == UPMAC_STATUS_UP_TO_DATE || item.status == UPMAC_STATUS_UPDATED) {
        cell.versionLabel.font = [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightMedium];
        cell.versionLabel.stringValue = curV;
        cell.versionLabel.textColor = [NSColor labelColor];
        cell.metaStatusLabel.stringValue = (item.status == UPMAC_STATUS_UPDATED) ? @"Обновлено" : @"Актуально";
        cell.metaStatusLabel.textColor = [NSColor secondaryLabelColor];

        [cell.rowSpinner stopAnimation:nil];
        cell.rowProgressBar.hidden = YES;
        cell.actionButton.hidden = YES;
        cell.doneCheckView.hidden = NO;
    } else {
        cell.versionLabel.font = [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightMedium];
        cell.versionLabel.stringValue = curV;
        cell.versionLabel.textColor = [NSColor secondaryLabelColor];
        cell.metaStatusLabel.stringValue = (item.status == UPMAC_STATUS_CHECK_ERROR) ? @"Ошибка проверки" : @"Нет источника";
        cell.metaStatusLabel.textColor = [NSColor tertiaryLabelColor];

        [cell.rowSpinner stopAnimation:nil];
        cell.rowProgressBar.hidden = YES;
        cell.actionButton.hidden = YES;
        cell.doneCheckView.hidden = YES;
    }

    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    NSInteger row = self.tableView.selectedRow;
    if (row >= 0 && (NSUInteger)row < self.filteredApps.count) {
        self.selectedAppId = self.filteredApps[(NSUInteger)row].appId;
    } else {
        self.selectedAppId = nil;
    }
    [self updateInspectorForSelection];
}

@end

void upmac_run_app(void) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        UpMacAppDelegate *delegate = [[UpMacAppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }
}
