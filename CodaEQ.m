//
//  CodaEQ.m  —  Coda 均衡器插件 v0.1.3 (实验版)
//  CodaVer|EQ|0.1.3
//
//  形态：单个 arm64 dylib，导入 LiveContainer 的 Coda 专属模块文件夹，
//  由 TweakLoader 在 Coda 进程内加载（与 CodaTweak / 歌词增强同类）。
//  不是 Coda 官方 .codaplugin：官方 JS 插件只交音源数据、没有音频 DSP
//  与自定义界面能力，做不了均衡器。
//
//  原理（对 Coda 0.1.7 源码核对过）：
//    每首歌一个 AudioPlayer / AVAudioEngine，链路是
//    inputNode -> TimePitch(rate) -> AutoMix 三段 EQ -> mainMixerNode
//    本插件 swizzle -[AVAudioEngine connect:to:format:]，在
//    「AutoMix EQ -> mainMixer」这一步把自己的链插进去：
//    AutoMix EQ -> 10 段 EQ -> 混响 -> 延迟 -> mainMixer
//    AutoMix 自己的三段 EQ 不动，过渡动画照常；两个 deck 各有一条链，
//    共用同一份设置。开关/预设只改参数、不重连图，避免爆音与崩溃。
//
//  入口：悬浮「EQ」按钮（可拖动），点开面板。设置存 NSUserDefaults。
//

#if __has_include(<UIKit/UIKit.h>)
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#else
#import "CodaEQStub.h"
double fabs(double);
float fabsf(float);
float roundf(float);
void *memset(void *, int, size_t);
#endif
#if __has_include(<UIKit/UIKit.h>)
#include <math.h>
#include <string.h>
#endif

static NSString *const CodaEQVersionMark = @"CodaVer|EQ|0.1.3";
static const NSInteger CodaEQButtonTag = 0x45513031; // 'EQ01'
#define BAND_COUNT 10

static const float kBandFrequencies[BAND_COUNT] = {
    32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000
};
static NSString *const kBandLabels[BAND_COUNT] = {
    @"32", @"64", @"125", @"250", @"500", @"1k", @"2k", @"4k", @"8k", @"16k"
};

#pragma mark - 预设

typedef struct {
    NSString *name;
    float gains[BAND_COUNT];
    float preamp;
} CodaEQPreset;

// 第 0 个是「自定义」占位，点它不改参数。
static const CodaEQPreset kPresets[] = {
    { @"自定义", {0,0,0,0,0,0,0,0,0,0}, 0 },
    { @"平直",   {0,0,0,0,0,0,0,0,0,0}, 0 },
    { @"低音增强", {6,5,4,2,0,0,0,0,0,0}, -4 },
    { @"人声",   {-2,-1,0,1,3,4,3,2,1,0}, -3 },
    { @"高音清亮", {0,0,0,0,0,1,2,4,5,4}, -3 },
    { @"摇滚",   {5,4,2,0,-1,1,3,4,4,3}, -4 },
    { @"流行",   {3,2,1,2,3,2,1,2,3,2}, -4 },
    { @"爵士",   {4,3,2,2,1,1,2,3,3,2}, -3 },
    { @"古典",   {3,2,1,0,0,0,1,2,3,4}, -3 },
    { @"电子",   {6,5,3,1,-1,1,2,3,4,4}, -5 },
    { @"播客",   {-4,-3,-1,1,3,4,3,1,0,-2}, -3 },
    { @"夜晚响度", {5,4,2,0,-1,0,1,2,4,3}, -4 },
    { @"温暖",   {4,3,3,2,1,0,-1,-2,-3,-3}, -3 },
};
static const NSInteger kPresetCount = sizeof(kPresets) / sizeof(kPresets[0]);

typedef struct {
    NSString *name;
    BOOL reverbOn;
    NSInteger reverbPreset; // AVAudioUnitReverbPreset 原始值
    float reverbWet;        // 0-100
    BOOL delayOn;
    float delayTime;        // 秒
    float delayFeedback;    // -100..100
    float delayWet;         // 0-100
} CodaEQScene;

// 音效场景：混响 + 延迟的组合预设。
static const CodaEQScene kScenes[] = {
    { @"原声",   NO,  1, 0,  NO, 0.28, 25, 0 },
    { @"小房间", YES, 0, 14, NO, 0.28, 25, 0 },
    { @"音乐厅", YES, 4, 22, NO, 0.28, 25, 0 },
    { @"教堂",   YES, 8, 30, NO, 0.28, 25, 0 },
    { @"板式",   YES, 5, 18, NO, 0.28, 25, 0 },
    { @"轻回声", NO,  1, 0,  YES, 0.28, 28, 14 },
    { @"空间感", YES, 3, 20, YES, 0.34, 30, 10 },
    { @"梦幻",   YES, 8, 34, YES, 0.42, 42, 16 },
};
static const NSInteger kSceneCount = sizeof(kScenes) / sizeof(kScenes[0]);

// 混响类型 chips：名字 -> AVAudioUnitReverbPreset 原始值
static NSString *const kReverbNames[] = {
    @"小房间", @"中房间", @"大房间", @"中大厅", @"大厅", @"板式", @"教堂", @"大厅 II"
};
static const NSInteger kReverbValues[] = { 0, 1, 2, 3, 4, 5, 8, 12 };
static const NSInteger kReverbCount = 8;

#pragma mark - 设置

typedef struct {
    BOOL enabled;
    BOOL antiClip;
    NSInteger presetIndex;
    float preamp;
    float gains[BAND_COUNT];
    NSInteger sceneIndex; // -1 = 自定义
    BOOL reverbOn;
    NSInteger reverbPreset;
    float reverbWet;
    BOOL delayOn;
    float delayTime;
    float delayFeedback;
    float delayWet;
    float balance; // -1 左 .. 1 右
} CodaEQSettings;

static CodaEQSettings gSettings;
static NSMapTable *gChains; // AVAudioEngine(weak) -> {eq, reverb, delay, reverbPreset}
static BOOL gInserting = NO;
static BOOL gButtonHiddenForSession = NO;

static float CodaEQClamp(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

static void CodaEQLoadSettings(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    memset(&gSettings, 0, sizeof(gSettings));
    gSettings.enabled = YES;
    gSettings.antiClip = YES;
    gSettings.presetIndex = 1; // 平直
    gSettings.sceneIndex = 0;  // 原声
    gSettings.reverbPreset = 1;
    gSettings.reverbWet = 18;
    gSettings.delayTime = 0.28f;
    gSettings.delayFeedback = 28;
    gSettings.delayWet = 14;

    if ([d objectForKey:@"CodaEQ.enabled"]) gSettings.enabled = [d boolForKey:@"CodaEQ.enabled"];
    if ([d objectForKey:@"CodaEQ.antiClip"]) gSettings.antiClip = [d boolForKey:@"CodaEQ.antiClip"];
    if ([d objectForKey:@"CodaEQ.presetIndex"]) gSettings.presetIndex = [d integerForKey:@"CodaEQ.presetIndex"];
    if ([d objectForKey:@"CodaEQ.preamp"]) gSettings.preamp = [d floatForKey:@"CodaEQ.preamp"];
    NSArray *gains = [d objectForKey:@"CodaEQ.gains"];
    if ([gains isKindOfClass:[NSArray class]]) {
        for (NSInteger i = 0; i < BAND_COUNT && i < (NSInteger)[gains count]; i++) {
            id v = [gains objectAtIndex:(NSUInteger)i];
            if ([v isKindOfClass:[NSNumber class]]) {
                gSettings.gains[i] = CodaEQClamp([v floatValue], -12, 12);
            }
        }
    }
    if ([d objectForKey:@"CodaEQ.sceneIndex"]) gSettings.sceneIndex = [d integerForKey:@"CodaEQ.sceneIndex"];
    if ([d objectForKey:@"CodaEQ.reverbOn"]) gSettings.reverbOn = [d boolForKey:@"CodaEQ.reverbOn"];
    if ([d objectForKey:@"CodaEQ.reverbPreset"]) gSettings.reverbPreset = [d integerForKey:@"CodaEQ.reverbPreset"];
    if ([d objectForKey:@"CodaEQ.reverbWet"]) gSettings.reverbWet = [d floatForKey:@"CodaEQ.reverbWet"];
    if ([d objectForKey:@"CodaEQ.delayOn"]) gSettings.delayOn = [d boolForKey:@"CodaEQ.delayOn"];
    if ([d objectForKey:@"CodaEQ.delayTime"]) gSettings.delayTime = [d floatForKey:@"CodaEQ.delayTime"];
    if ([d objectForKey:@"CodaEQ.delayFeedback"]) gSettings.delayFeedback = [d floatForKey:@"CodaEQ.delayFeedback"];
    if ([d objectForKey:@"CodaEQ.delayWet"]) gSettings.delayWet = [d floatForKey:@"CodaEQ.delayWet"];
    if ([d objectForKey:@"CodaEQ.balance"]) gSettings.balance = [d floatForKey:@"CodaEQ.balance"];

    gSettings.preamp = CodaEQClamp(gSettings.preamp, -12, 6);
    gSettings.reverbWet = CodaEQClamp(gSettings.reverbWet, 0, 60);
    gSettings.delayTime = CodaEQClamp(gSettings.delayTime, 0.05f, 1.0f);
    gSettings.delayFeedback = CodaEQClamp(gSettings.delayFeedback, 0, 70);
    gSettings.delayWet = CodaEQClamp(gSettings.delayWet, 0, 50);
    gSettings.balance = CodaEQClamp(gSettings.balance, -1, 1);
    if (gSettings.presetIndex < 0 || gSettings.presetIndex >= kPresetCount) gSettings.presetIndex = 0;
    if (gSettings.sceneIndex < -1 || gSettings.sceneIndex >= kSceneCount) gSettings.sceneIndex = -1;
}

static void CodaEQSaveSettings(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setBool:gSettings.enabled forKey:@"CodaEQ.enabled"];
    [d setBool:gSettings.antiClip forKey:@"CodaEQ.antiClip"];
    [d setInteger:gSettings.presetIndex forKey:@"CodaEQ.presetIndex"];
    [d setFloat:gSettings.preamp forKey:@"CodaEQ.preamp"];
    NSMutableArray *gains = [NSMutableArray array];
    for (NSInteger i = 0; i < BAND_COUNT; i++) {
        [gains addObject:[NSNumber numberWithFloat:gSettings.gains[i]]];
    }
    [d setObject:gains forKey:@"CodaEQ.gains"];
    [d setInteger:gSettings.sceneIndex forKey:@"CodaEQ.sceneIndex"];
    [d setBool:gSettings.reverbOn forKey:@"CodaEQ.reverbOn"];
    [d setInteger:gSettings.reverbPreset forKey:@"CodaEQ.reverbPreset"];
    [d setFloat:gSettings.reverbWet forKey:@"CodaEQ.reverbWet"];
    [d setBool:gSettings.delayOn forKey:@"CodaEQ.delayOn"];
    [d setFloat:gSettings.delayTime forKey:@"CodaEQ.delayTime"];
    [d setFloat:gSettings.delayFeedback forKey:@"CodaEQ.delayFeedback"];
    [d setFloat:gSettings.delayWet forKey:@"CodaEQ.delayWet"];
    [d setFloat:gSettings.balance forKey:@"CodaEQ.balance"];
    [d synchronize];
}

#pragma mark - 音频链

static float CodaEQEffectivePreamp(void) {
    if (!gSettings.antiClip) return gSettings.preamp;
    float maxGain = 0;
    for (NSInteger i = 0; i < BAND_COUNT; i++) {
        if (gSettings.gains[i] > maxGain) maxGain = gSettings.gains[i];
    }
    // 允许最高频段总增益到 +3dB，超出部分用前级压回来，防削波。
    float cap = 3.0f - maxGain;
    return gSettings.preamp < cap ? gSettings.preamp : cap;
}

static void CodaEQApplyToChain(AVAudioEngine *engine, NSMutableDictionary *chain) {
    AVAudioUnitEQ *eq = [chain objectForKey:@"eq"];
    AVAudioUnitReverb *reverb = [chain objectForKey:@"reverb"];
    AVAudioUnitDelay *delay = [chain objectForKey:@"delay"];
    BOOL on = gSettings.enabled;

    eq.bypass = !on;
    eq.globalGain = on ? CodaEQEffectivePreamp() : 0;
    NSArray *bands = eq.bands;
    for (NSInteger i = 0; i < BAND_COUNT && i < (NSInteger)[bands count]; i++) {
        AVAudioUnitEQFilterParameters *band = [bands objectAtIndex:(NSUInteger)i];
        band.filterType = AVAudioUnitEQFilterTypeParametric;
        band.frequency = kBandFrequencies[i];
        band.bandwidth = 1.0f;
        band.gain = on ? gSettings.gains[i] : 0;
        band.bypass = !on;
    }

    NSNumber *loadedPreset = [chain objectForKey:@"reverbPreset"];
    if (!loadedPreset || [loadedPreset integerValue] != gSettings.reverbPreset) {
        [reverb loadFactoryPreset:(AVAudioUnitReverbPreset)gSettings.reverbPreset];
        [chain setObject:[NSNumber numberWithInteger:gSettings.reverbPreset] forKey:@"reverbPreset"];
    }
    reverb.bypass = !(on && gSettings.reverbOn);
    reverb.wetDryMix = (on && gSettings.reverbOn) ? gSettings.reverbWet : 0;

    delay.bypass = !(on && gSettings.delayOn);
    delay.delayTime = gSettings.delayTime;
    delay.feedback = gSettings.delayFeedback;
    delay.lowPassCutoff = 12000;
    delay.wetDryMix = (on && gSettings.delayOn) ? gSettings.delayWet : 0;

    engine.mainMixerNode.pan = on ? gSettings.balance : 0;
}

static void CodaEQApplyToAllChains(void) {
    if (!gChains) return;
    NSArray *engines = [[gChains keyEnumerator] allObjects];
    for (NSUInteger i = 0; i < [engines count]; i++) {
        AVAudioEngine *engine = [engines objectAtIndex:i];
        NSMutableDictionary *chain = [gChains objectForKey:engine];
        if (engine && chain) {
            @try { CodaEQApplyToChain(engine, chain); } @catch (id e) {}
        }
    }
}

static NSMutableDictionary *CodaEQChainForEngine(AVAudioEngine *engine) {
    NSMutableDictionary *chain = [gChains objectForKey:engine];
    if (chain) return chain;

    AVAudioUnitEQ *eq = [[AVAudioUnitEQ alloc] initWithNumberOfBands:BAND_COUNT];
    AVAudioUnitReverb *reverb = [[AVAudioUnitReverb alloc] init];
    AVAudioUnitDelay *delay = [[AVAudioUnitDelay alloc] init];
    if (!eq || !reverb || !delay) return nil;

    chain = [NSMutableDictionary dictionary];
    [chain setObject:eq forKey:@"eq"];
    [chain setObject:reverb forKey:@"reverb"];
    [chain setObject:delay forKey:@"delay"];
    [gChains setObject:chain forKey:engine];

    if (eq.engine != engine) [engine attachNode:eq];
    if (reverb.engine != engine) [engine attachNode:reverb];
    if (delay.engine != engine) [engine attachNode:delay];
    CodaEQApplyToChain(engine, chain);
    NSLog(@"[CodaEQ] 已为一个播放引擎插入 EQ 链 (engines=%lu)",
          (unsigned long)[gChains count]);
    return chain;
}

@interface AVAudioEngine (CodaEQ)
- (void)codaeq_connect:(AVAudioNode *)from to:(AVAudioNode *)to format:(AVAudioFormat *)format;
@end

@implementation AVAudioEngine (CodaEQ)
- (void)codaeq_connect:(AVAudioNode *)from to:(AVAudioNode *)to format:(AVAudioFormat *)format {
    // swizzle 后这里调用 codaeq_connect: 即原实现。
    BOOL isMixerIn = (to == (AVAudioNode *)self.mainMixerNode);
    BOOL fromAutoMixEQ = [from isKindOfClass:[AVAudioUnitEQ class]];
    if (!gInserting && isMixerIn && fromAutoMixEQ && gChains) {
        NSMutableDictionary *existing = [gChains objectForKey:self];
        AVAudioUnitEQ *ourEQ = existing ? [existing objectForKey:@"eq"] : nil;
        if (from != (AVAudioNode *)ourEQ) {
            @try {
                NSMutableDictionary *chain = CodaEQChainForEngine(self);
                if (chain) {
                    gInserting = YES;
                    [self codaeq_connect:from to:[chain objectForKey:@"eq"] format:format];
                    [self codaeq_connect:[chain objectForKey:@"eq"] to:[chain objectForKey:@"reverb"] format:nil];
                    [self codaeq_connect:[chain objectForKey:@"reverb"] to:[chain objectForKey:@"delay"] format:nil];
                    [self codaeq_connect:[chain objectForKey:@"delay"] to:to format:nil];
                    gInserting = NO;
                    return;
                }
            } @catch (id e) {
                gInserting = NO;
                NSLog(@"[CodaEQ] 插入 EQ 链失败，走原链路: %@", e);
            }
        }
    }
    [self codaeq_connect:from to:to format:format];
}
@end

static UIWindow *CodaEQKeyWindow(void);

#pragma mark - 面板

@interface CodaEQViewController : UIViewController {
    UIScrollView *_scroll;
    CGFloat _builtWidth;
}
@end

static UILabel *CodaEQLabel(NSString *text, CGFloat size, BOOL bold, UIColor *color) {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
    label.text = text;
    label.font = bold ? [UIFont boldSystemFontOfSize:size] : [UIFont systemFontOfSize:size];
    label.textColor = color;
    return label;
}

static UIButton *CodaEQChip(NSString *title, NSInteger tag, id target, SEL action) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.tag = tag;
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:14];
    button.backgroundColor = [UIColor tertiarySystemBackgroundColor];
    button.layer.cornerRadius = 9;
    button.layer.masksToBounds = YES;
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

static void CodaEQStyleChip(UIButton *button, BOOL selected) {
    if (!button) return;
    button.backgroundColor = selected ? [UIColor systemBlueColor]
                                      : [UIColor tertiarySystemBackgroundColor];
    [button setTitleColor:selected ? [UIColor whiteColor] : [UIColor labelColor]
                 forState:UIControlStateNormal];
}

@implementation CodaEQViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    _scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _scroll.alwaysBounceVertical = YES;
    _scroll.backgroundColor = [UIColor systemBackgroundColor];
    [self.view addSubview:_scroll];
    _builtWidth = 0;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _scroll.frame = self.view.bounds;
    CGFloat width = self.view.bounds.size.width;
    if (fabs(width - _builtWidth) > 1) {
        _builtWidth = width;
        [self rebuild];
    }
}

- (void)rebuild {
    CGPoint offset = _scroll.contentOffset;
    NSArray *old = [[_scroll subviews] copy];
    for (NSUInteger i = 0; i < [old count]; i++) {
        [[old objectAtIndex:i] removeFromSuperview];
    }

    CGFloat W = _builtWidth;
    CGFloat margin = 16;
    CGFloat contentW = W - margin * 2;
    CGFloat y = 14;

    // 标题行
    UILabel *title = CodaEQLabel(@"均衡器", 22, YES, [UIColor labelColor]);
    title.frame = CGRectMake(margin, y, 160, 30);
    [_scroll addSubview:title];
    UIButton *close = CodaEQChip(@"关闭", 900, self, @selector(closeTapped));
    close.frame = CGRectMake(W - margin - 64, y, 64, 32);
    [_scroll addSubview:close];
    y += 42;

    UILabel *sub = CodaEQLabel(@"10 段 EQ · 预设 · 混响/延迟 · 左右平衡，改动实时生效",
                               12, NO, [UIColor secondaryLabelColor]);
    sub.frame = CGRectMake(margin, y, contentW, 18);
    [_scroll addSubview:sub];
    y += 28;

    y = [self addSwitchRowAtY:y width:W title:@"启用均衡器" tag:800 on:gSettings.enabled];
    y = [self addSwitchRowAtY:y width:W title:@"防爆音（自动压前级）" tag:801 on:gSettings.antiClip];
    y += 6;

    y = [self addSectionAtY:y width:W title:@"音效预设"];
    y = [self addChipsAtY:y width:W count:kPresetCount tagBase:300
                   action:@selector(presetTapped:) nameBlock:^NSString *(NSInteger i) {
                       return kPresets[i].name;
                   }];
    y += 4;
    y = [self addSliderRowAtY:y width:W title:@"前级" tag:110
                          min:-12 max:6 value:gSettings.preamp];
    for (NSInteger i = 0; i < BAND_COUNT; i++) {
        y = [self addSliderRowAtY:y width:W
                            title:[NSString stringWithFormat:@"%@ Hz", kBandLabels[i]]
                              tag:100 + i min:-12 max:12 value:gSettings.gains[i]];
    }
    y += 6;

    y = [self addSectionAtY:y width:W title:@"音效场景（混响 + 延迟）"];
    y = [self addChipsAtY:y width:W count:kSceneCount tagBase:400
                   action:@selector(sceneTapped:) nameBlock:^NSString *(NSInteger i) {
                       return kScenes[i].name;
                   }];
    y += 4;
    y = [self addSwitchRowAtY:y width:W title:@"混响" tag:802 on:gSettings.reverbOn];
    y = [self addChipsAtY:y width:W count:kReverbCount tagBase:500
                   action:@selector(reverbTapped:) nameBlock:^NSString *(NSInteger i) {
                       return kReverbNames[i];
                   }];
    y = [self addSliderRowAtY:y width:W title:@"混响量" tag:111
                          min:0 max:60 value:gSettings.reverbWet];
    y = [self addSwitchRowAtY:y width:W title:@"延迟回声" tag:803 on:gSettings.delayOn];
    y = [self addSliderRowAtY:y width:W title:@"延迟时间" tag:112
                          min:50 max:1000 value:gSettings.delayTime * 1000];
    y = [self addSliderRowAtY:y width:W title:@"反馈" tag:113
                          min:0 max:70 value:gSettings.delayFeedback];
    y = [self addSliderRowAtY:y width:W title:@"回声量" tag:114
                          min:0 max:50 value:gSettings.delayWet];
    y += 6;

    y = [self addSectionAtY:y width:W title:@"声道"];
    y = [self addSliderRowAtY:y width:W title:@"左右平衡" tag:115
                          min:-100 max:100 value:gSettings.balance * 100];
    y += 10;

    UIButton *reset = CodaEQChip(@"全部重置", 901, self, @selector(resetTapped));
    reset.frame = CGRectMake(margin, y, (contentW - 10) / 2, 40);
    [_scroll addSubview:reset];
    UIButton *hide = CodaEQChip(@"隐藏悬浮按钮", 902, self, @selector(hideTapped));
    hide.frame = CGRectMake(margin + (contentW + 10) / 2, y, (contentW - 10) / 2, 40);
    [_scroll addSubview:hide];
    y += 52;

    UILabel *hint = CodaEQLabel(@"隐藏后本次运行不再显示，杀掉 Coda 重开恢复。\n插件出问题时：LiveContainer 里把 CodaEQ.dylib 从 Coda 的模块文件夹移走，彻底重开 Coda 即恢复原样。",
                                12, NO, [UIColor secondaryLabelColor]);
    hint.numberOfLines = 0;
    hint.frame = CGRectMake(margin, y, contentW, 54);
    [_scroll addSubview:hint];
    y += 66;

    _scroll.contentSize = CGSizeMake(W, y);
    _scroll.contentOffset = offset;
    [self refreshSelection];
    [self refreshValues];
}

- (CGFloat)addSectionAtY:(CGFloat)y width:(CGFloat)W title:(NSString *)title {
    UILabel *label = CodaEQLabel(title, 15, YES, [UIColor labelColor]);
    label.frame = CGRectMake(16, y, W - 32, 24);
    [_scroll addSubview:label];
    return y + 30;
}

- (CGFloat)addSwitchRowAtY:(CGFloat)y width:(CGFloat)W title:(NSString *)title
                       tag:(NSInteger)tag on:(BOOL)on {
    UILabel *label = CodaEQLabel(title, 15, NO, [UIColor labelColor]);
    label.frame = CGRectMake(16, y + 6, W - 32 - 60, 24);
    [_scroll addSubview:label];
    UISwitch *sw = [[UISwitch alloc] initWithFrame:CGRectMake(W - 16 - 52, y + 2, 52, 32)];
    sw.tag = tag;
    sw.on = on;
    [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
    [_scroll addSubview:sw];
    return y + 42;
}

- (CGFloat)addSliderRowAtY:(CGFloat)y width:(CGFloat)W title:(NSString *)title
                       tag:(NSInteger)tag min:(float)min max:(float)max value:(float)value {
    UILabel *label = CodaEQLabel(title, 13, NO, [UIColor labelColor]);
    label.frame = CGRectMake(16, y + 8, 72, 20);
    [_scroll addSubview:label];
    UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(92, y + 2, W - 92 - 78, 32)];
    slider.tag = tag;
    slider.minimumValue = min;
    slider.maximumValue = max;
    slider.value = value;
    slider.continuous = YES;
    [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
    [_scroll addSubview:slider];
    UILabel *valueLabel = CodaEQLabel(@"", 12, NO, [UIColor secondaryLabelColor]);
    valueLabel.tag = tag + 100;
    valueLabel.textAlignment = NSTextAlignmentRight;
    valueLabel.frame = CGRectMake(W - 16 - 62, y + 8, 62, 20);
    [_scroll addSubview:valueLabel];
    return y + 38;
}

- (CGFloat)addChipsAtY:(CGFloat)y width:(CGFloat)W count:(NSInteger)count
               tagBase:(NSInteger)tagBase action:(SEL)action
             nameBlock:(NSString *(^)(NSInteger))nameBlock {
    NSInteger cols = W > 430 ? 5 : 4;
    CGFloat gap = 8;
    CGFloat chipW = (W - 32 - gap * (cols - 1)) / cols;
    CGFloat chipH = 34;
    for (NSInteger i = 0; i < count; i++) {
        NSInteger col = i % cols;
        NSInteger row = i / cols;
        UIButton *chip = CodaEQChip(nameBlock(i), tagBase + i, self, action);
        chip.frame = CGRectMake(16 + col * (chipW + gap), y + row * (chipH + gap), chipW, chipH);
        [_scroll addSubview:chip];
    }
    NSInteger rows = (count + cols - 1) / cols;
    return y + rows * (chipH + gap);
}

- (NSString *)valueTextForTag:(NSInteger)tag {
    if (tag >= 100 && tag < 100 + BAND_COUNT) {
        return [NSString stringWithFormat:@"%+.1f dB", gSettings.gains[tag - 100]];
    }
    switch (tag) {
        case 110: return [NSString stringWithFormat:@"%+.1f dB", gSettings.preamp];
        case 111: return [NSString stringWithFormat:@"%.0f%%", gSettings.reverbWet];
        case 112: return [NSString stringWithFormat:@"%.0f ms", gSettings.delayTime * 1000];
        case 113: return [NSString stringWithFormat:@"%.0f%%", gSettings.delayFeedback];
        case 114: return [NSString stringWithFormat:@"%.0f%%", gSettings.delayWet];
        case 115: {
            float b = gSettings.balance;
            if (fabsf(b) < 0.03f) return @"居中";
            return [NSString stringWithFormat:@"%@ %.0f", b < 0 ? @"左" : @"右", fabsf(b) * 100];
        }
    }
    return @"";
}

- (void)refreshValues {
    for (NSInteger tag = 100; tag <= 115; tag++) {
        UILabel *label = (UILabel *)[_scroll viewWithTag:tag + 100];
        if ([label isKindOfClass:[UILabel class]]) label.text = [self valueTextForTag:tag];
    }
}

- (void)refreshSelection {
    for (NSInteger i = 0; i < kPresetCount; i++) {
        CodaEQStyleChip((UIButton *)[_scroll viewWithTag:300 + i], i == gSettings.presetIndex);
    }
    for (NSInteger i = 0; i < kSceneCount; i++) {
        CodaEQStyleChip((UIButton *)[_scroll viewWithTag:400 + i], i == gSettings.sceneIndex);
    }
    for (NSInteger i = 0; i < kReverbCount; i++) {
        CodaEQStyleChip((UIButton *)[_scroll viewWithTag:500 + i],
                        kReverbValues[i] == gSettings.reverbPreset);
    }
}

- (void)syncSliders {
    UISlider *preamp = (UISlider *)[_scroll viewWithTag:110];
    if (preamp) preamp.value = gSettings.preamp;
    for (NSInteger i = 0; i < BAND_COUNT; i++) {
        UISlider *slider = (UISlider *)[_scroll viewWithTag:100 + i];
        if (slider) slider.value = gSettings.gains[i];
    }
    UISlider *rw = (UISlider *)[_scroll viewWithTag:111];
    if (rw) rw.value = gSettings.reverbWet;
    UISlider *dt = (UISlider *)[_scroll viewWithTag:112];
    if (dt) dt.value = gSettings.delayTime * 1000;
    UISlider *df = (UISlider *)[_scroll viewWithTag:113];
    if (df) df.value = gSettings.delayFeedback;
    UISlider *dw = (UISlider *)[_scroll viewWithTag:114];
    if (dw) dw.value = gSettings.delayWet;
    UISwitch *rs = (UISwitch *)[_scroll viewWithTag:802];
    if (rs) rs.on = gSettings.reverbOn;
    UISwitch *ds = (UISwitch *)[_scroll viewWithTag:803];
    if (ds) ds.on = gSettings.delayOn;
}

- (void)commit {
    CodaEQApplyToAllChains();
    CodaEQSaveSettings();
    [self refreshValues];
    [self refreshSelection];
}

#pragma mark 面板动作

- (void)sliderChanged:(UISlider *)slider {
    NSInteger tag = slider.tag;
    if (tag >= 100 && tag < 100 + BAND_COUNT) {
        float v = roundf(slider.value * 2) / 2;
        slider.value = v;
        gSettings.gains[tag - 100] = v;
        gSettings.presetIndex = 0;
    } else if (tag == 110) {
        float v = roundf(slider.value * 2) / 2;
        slider.value = v;
        gSettings.preamp = v;
        gSettings.presetIndex = 0;
    } else if (tag == 111) {
        gSettings.reverbWet = roundf(slider.value);
        gSettings.sceneIndex = -1;
    } else if (tag == 112) {
        gSettings.delayTime = roundf(slider.value / 10) * 10 / 1000;
        gSettings.sceneIndex = -1;
    } else if (tag == 113) {
        gSettings.delayFeedback = roundf(slider.value);
        gSettings.sceneIndex = -1;
    } else if (tag == 114) {
        gSettings.delayWet = roundf(slider.value);
        gSettings.sceneIndex = -1;
    } else if (tag == 115) {
        float v = roundf(slider.value / 5) * 5;
        slider.value = v;
        gSettings.balance = v / 100;
    }
    [self commit];
}

- (void)switchChanged:(UISwitch *)sw {
    switch (sw.tag) {
        case 800: gSettings.enabled = sw.on; break;
        case 801: gSettings.antiClip = sw.on; break;
        case 802: gSettings.reverbOn = sw.on; gSettings.sceneIndex = -1; break;
        case 803: gSettings.delayOn = sw.on; gSettings.sceneIndex = -1; break;
    }
    [self commit];
}

- (void)presetTapped:(UIButton *)button {
    NSInteger index = button.tag - 300;
    if (index <= 0 || index >= kPresetCount) return;
    gSettings.presetIndex = index;
    gSettings.preamp = kPresets[index].preamp;
    for (NSInteger i = 0; i < BAND_COUNT; i++) gSettings.gains[i] = kPresets[index].gains[i];
    if (!gSettings.enabled) {
        gSettings.enabled = YES;
        UISwitch *sw = (UISwitch *)[_scroll viewWithTag:800];
        if (sw) sw.on = YES;
    }
    [self syncSliders];
    [self commit];
}

- (void)sceneTapped:(UIButton *)button {
    NSInteger index = button.tag - 400;
    if (index < 0 || index >= kSceneCount) return;
    gSettings.sceneIndex = index;
    gSettings.reverbOn = kScenes[index].reverbOn;
    gSettings.reverbPreset = kScenes[index].reverbPreset;
    gSettings.reverbWet = kScenes[index].reverbWet;
    gSettings.delayOn = kScenes[index].delayOn;
    gSettings.delayTime = kScenes[index].delayTime;
    gSettings.delayFeedback = kScenes[index].delayFeedback;
    gSettings.delayWet = kScenes[index].delayWet;
    if (index > 0 && !gSettings.enabled) {
        gSettings.enabled = YES;
        UISwitch *sw = (UISwitch *)[_scroll viewWithTag:800];
        if (sw) sw.on = YES;
    }
    [self syncSliders];
    [self commit];
}

- (void)reverbTapped:(UIButton *)button {
    NSInteger index = button.tag - 500;
    if (index < 0 || index >= kReverbCount) return;
    gSettings.reverbPreset = kReverbValues[index];
    gSettings.reverbOn = YES;
    gSettings.sceneIndex = -1;
    [self syncSliders];
    [self commit];
}

- (void)resetTapped {
    gSettings.enabled = YES;
    gSettings.antiClip = YES;
    gSettings.presetIndex = 1;
    gSettings.preamp = 0;
    for (NSInteger i = 0; i < BAND_COUNT; i++) gSettings.gains[i] = 0;
    gSettings.sceneIndex = 0;
    gSettings.reverbOn = NO;
    gSettings.reverbPreset = 1;
    gSettings.reverbWet = 18;
    gSettings.delayOn = NO;
    gSettings.delayTime = 0.28f;
    gSettings.delayFeedback = 28;
    gSettings.delayWet = 14;
    gSettings.balance = 0;
    [self rebuild];
    [self commit];
}

- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)hideTapped {
    gButtonHiddenForSession = YES;
    UIView *button = nil;
    UIWindow *window = CodaEQKeyWindow();
    if (window) button = [window viewWithTag:CodaEQButtonTag];
    if (button) button.hidden = YES;
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

#pragma mark - 悬浮按钮

@interface CodaEQController : NSObject {
    UIButton *_button;
    double _lastDragEnd;
    BOOL _dragged;
}
- (void)installButton;
@end

static CodaEQController *gController;

static UIWindow *CodaEQKeyWindow(void) {
    UIApplication *app = [UIApplication sharedApplication];
    NSArray *scenes = [[app connectedScenes] allObjects];
    for (NSUInteger i = 0; i < [scenes count]; i++) {
        id scene = [scenes objectAtIndex:i];
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        NSArray *windows = [(UIWindowScene *)scene windows];
        for (NSUInteger j = 0; j < [windows count]; j++) {
            UIWindow *window = [windows objectAtIndex:j];
            if ([window isKeyWindow]) return window;
        }
    }
    for (NSUInteger i = 0; i < [scenes count]; i++) {
        id scene = [scenes objectAtIndex:i];
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindow *window = [[(UIWindowScene *)scene windows] firstObject];
        if (window) return window;
    }
    return nil;
}

@implementation CodaEQController

- (void)installButton {
    if (gButtonHiddenForSession) return;
    UIWindow *window = CodaEQKeyWindow();
    if (!window) return;
    if (!_button) {
        _button = [UIButton buttonWithType:UIButtonTypeCustom];
        _button.tag = CodaEQButtonTag;
        [_button setTitle:@"EQ" forState:UIControlStateNormal];
        [_button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        _button.titleLabel.font = [UIFont boldSystemFontOfSize:15];
        _button.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.10 alpha:0.82];
        _button.layer.cornerRadius = 26;
        _button.layer.masksToBounds = YES;
        _button.layer.borderWidth = 1;
        _button.layer.borderColor = ((UIColor *)[UIColor colorWithRed:1 green:1 blue:1 alpha:0.35]).CGColor;
        [_button addTarget:self action:@selector(buttonTapped)
          forControlEvents:UIControlEventTouchUpInside];
        UIPanGestureRecognizer *pan =
            [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(buttonPanned:)];
        pan.cancelsTouchesInView = NO;
        [_button addGestureRecognizer:pan];
    }
    CGFloat W = window.bounds.size.width;
    CGFloat H = window.bounds.size.height;
    if (_button.superview != window) {
        [_button removeFromSuperview];
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        float rx = [d objectForKey:@"CodaEQ.buttonX"] ? [d floatForKey:@"CodaEQ.buttonX"] : 0.88f;
        float ry = [d objectForKey:@"CodaEQ.buttonY"] ? [d floatForKey:@"CodaEQ.buttonY"] : 0.72f;
        _button.frame = CGRectMake(0, 0, 52, 52);
        _button.center = CGPointMake(CodaEQClamp(rx, 0.06f, 0.94f) * W,
                                     CodaEQClamp(ry, 0.06f, 0.94f) * H);
        [window addSubview:_button];
    }
    _button.hidden = NO;
    [window bringSubviewToFront:_button];
}

- (void)buttonPanned:(UIPanGestureRecognizer *)pan {
    UIWindow *window = CodaEQKeyWindow();
    if (!window || !_button) return;
    CGPoint translation = [pan translationInView:window];
    if (pan.state == UIGestureRecognizerStateBegan) _dragged = NO;
    if (fabs(translation.x) + fabs(translation.y) > 6) _dragged = YES;
    CGPoint center = _button.center;
    center.x = CodaEQClamp(center.x + translation.x, 30, window.bounds.size.width - 30);
    center.y = CodaEQClamp(center.y + translation.y, 60, window.bounds.size.height - 40);
    _button.center = center;
    [pan setTranslation:CGPointMake(0, 0) inView:window];
    if (pan.state == UIGestureRecognizerStateEnded ||
        pan.state == UIGestureRecognizerStateCancelled) {
        _lastDragEnd = CACurrentMediaTime();
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        [d setFloat:_button.center.x / window.bounds.size.width forKey:@"CodaEQ.buttonX"];
        [d setFloat:_button.center.y / window.bounds.size.height forKey:@"CodaEQ.buttonY"];
        [d synchronize];
    }
}

- (void)buttonTapped {
    if (_dragged && CACurrentMediaTime() - _lastDragEnd < 0.35) return;
    UIWindow *window = CodaEQKeyWindow();
    UIViewController *top = window ? window.rootViewController : nil;
    while (top && top.presentedViewController) top = top.presentedViewController;
    if (!top || [top isKindOfClass:[CodaEQViewController class]]) return;
    CodaEQViewController *panel = [[CodaEQViewController alloc] init];
    panel.modalPresentationStyle = UIModalPresentationPageSheet;
    [top presentViewController:panel animated:YES completion:nil];
}

- (void)appBecameActive:(NSNotification *)note {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self installButton]; });
}

@end

#pragma mark - 入口

__attribute__((constructor))
static void CodaEQInitialize(void) {
    @autoreleasepool {
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        NSString *bundlePath = [[NSBundle mainBundle] bundlePath] ?: @"";
        BOOL isCoda = [bundleID isEqualToString:@"wow.caicai.coda"] ||
                      [bundleID isEqualToString:@"wow.caicai.coda.dev"] ||
                      [bundlePath containsString:@"CodaIOS.app"];
        if (!isCoda) {
            NSLog(@"[CodaEQ] 非 Coda 进程 (%@ %@)，不启用", bundleID, bundlePath);
            return;
        }
        CodaEQLoadSettings();
        gChains = [NSMapTable weakToStrongObjectsMapTable];

        Class engineClass = objc_getClass("AVAudioEngine");
        if (engineClass) {
            Method original = class_getInstanceMethod(engineClass, @selector(connect:to:format:));
            Method swizzled = class_getInstanceMethod(engineClass, @selector(codaeq_connect:to:format:));
            if (original && swizzled) {
                method_exchangeImplementations(original, swizzled);
            } else {
                NSLog(@"[CodaEQ] connect:to:format: 未找到，EQ 链不会插入");
            }
        }

        gController = [[CodaEQController alloc] init];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:gController selector:@selector(appBecameActive:)
                       name:UIApplicationDidBecomeActiveNotification object:nil];
        [center addObserver:gController selector:@selector(appBecameActive:)
                       name:UIApplicationDidFinishLaunchingNotification object:nil];
        double delays[] = {1.0, 3.0, 6.0};
        for (int i = 0; i < 3; i++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ [gController installButton]; });
        }
        NSLog(@"[CodaEQ] 已加载 %@ preset=%ld scene=%ld enabled=%d",
              CodaEQVersionMark, (long)gSettings.presetIndex,
              (long)gSettings.sceneIndex, gSettings.enabled);
    }
}
