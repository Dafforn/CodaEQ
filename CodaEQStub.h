// Minimal declarations used ONLY when building without an Apple SDK
// (Linux cross-compile with -undefined dynamic_lookup). On macOS with
// Xcode, CodaEQ.m imports the real Foundation/UIKit/AVFoundation headers
// and this file is not used. Signatures mirror the public SDK ABI for
// the small API surface this plugin touches.
#pragma once
typedef unsigned long size_t;
typedef unsigned long uintptr_t;
typedef long long int64_t;

typedef signed char BOOL;
#define YES ((BOOL)1)
#define NO ((BOOL)0)
#ifndef nil
#define nil ((id)0)
#endif
typedef long NSInteger;
typedef unsigned long NSUInteger;
typedef double NSTimeInterval;
typedef double CGFloat;
typedef struct objc_class *Class;
typedef struct objc_selector *SEL;
typedef id (*IMP)(id, SEL, ...);

typedef struct { CGFloat x, y; } CGPoint;
typedef struct { CGFloat width, height; } CGSize;
typedef struct { CGPoint origin; CGSize size; } CGRect;
static inline CGRect CGRectMake(CGFloat x, CGFloat y, CGFloat w, CGFloat h) {
    CGRect r; r.origin.x = x; r.origin.y = y; r.size.width = w; r.size.height = h; return r;
}
static inline CGPoint CGPointMake(CGFloat x, CGFloat y) { CGPoint p; p.x = x; p.y = y; return p; }
static inline CGSize CGSizeMake(CGFloat w, CGFloat h) { CGSize s; s.width = w; s.height = h; return s; }

typedef struct CGColor *CGColorRef;

// libdispatch (subset)
typedef struct dispatch_queue_s *dispatch_queue_t;
typedef int64_t dispatch_time_t;
#define DISPATCH_TIME_NOW 0
#define NSEC_PER_SEC 1000000000ULL
// Real libdispatch: dispatch_get_main_queue() is a macro/inline that
// returns &_dispatch_main_q; there is NO _dispatch_get_main_queue symbol.
// (v0.1.0 declared it as a function and dlopen failed on device.)
extern struct dispatch_queue_s _dispatch_main_q;
#define dispatch_get_main_queue() ((dispatch_queue_t)&_dispatch_main_q)
dispatch_time_t dispatch_time(dispatch_time_t when, int64_t delta);
void dispatch_async(dispatch_queue_t queue, void (^block)(void));
void dispatch_after(dispatch_time_t when, dispatch_queue_t queue, void (^block)(void));

// objc runtime (subset)
Class objc_getClass(const char *name);
SEL sel_registerName(const char *str);
typedef struct objc_method *Method;
Method class_getInstanceMethod(Class cls, SEL name);
void method_exchangeImplementations(Method m1, Method m2);
void objc_setAssociatedObject(id object, const void *key, id value, uintptr_t policy);
id objc_getAssociatedObject(id object, const void *key);

@class NSString, NSArray, NSMutableArray, NSDictionary, NSMutableDictionary;
@class NSNumber, NSEnumerator, NSSet, NSNotification, NSNotificationCenter;
@class NSUserDefaults, NSMapTable, UIColor, UIFont, UIView, UIWindow;
@class UIViewController, UILabel, UISlider, UISwitch, UIButton, UIScrollView;
@class UIGestureRecognizer, UIPanGestureRecognizer, CALayer, UIApplication;
@class UIScene, UIWindowScene, AVAudioFormat, AVAudioNode, AVAudioEngine;

__attribute__((objc_root_class))
@interface NSObject { Class isa; }
+ (id)alloc;
+ (Class)class;
- (id)init;
- (Class)class;
- (BOOL)isKindOfClass:(Class)aClass;
- (BOOL)respondsToSelector:(SEL)aSelector;
- (id)copy;
@end

@interface NSString : NSObject
+ (id)stringWithFormat:(NSString *)format, ...;
+ (id)stringWithUTF8String:(const char *)nullTerminatedCString;
- (NSUInteger)length;
- (BOOL)isEqualToString:(NSString *)aString;
- (BOOL)containsString:(NSString *)aString;
@end

@interface NSNumber : NSObject
+ (id)numberWithFloat:(float)value;
+ (id)numberWithBool:(BOOL)value;
+ (id)numberWithInteger:(NSInteger)value;
- (float)floatValue;
- (BOOL)boolValue;
- (NSInteger)integerValue;
@end

@interface NSArray : NSObject
- (NSUInteger)count;
- (id)objectAtIndex:(NSUInteger)index;
- (id)firstObject;
- (BOOL)containsObject:(id)anObject;
@end
@interface NSMutableArray : NSArray
+ (id)array;
- (void)addObject:(id)anObject;
- (void)removeAllObjects;
@end

@interface NSDictionary : NSObject
- (id)objectForKey:(id)aKey;
@end
@interface NSMutableDictionary : NSDictionary
+ (id)dictionary;
- (void)setObject:(id)anObject forKey:(id)aKey;
@end

@interface NSSet : NSObject
- (NSArray *)allObjects;
@end
@interface NSEnumerator : NSObject
- (id)nextObject;
- (NSArray *)allObjects;
@end

@interface NSMapTable : NSObject
+ (id)weakToStrongObjectsMapTable;
- (void)setObject:(id)anObject forKey:(id)aKey;
- (id)objectForKey:(id)aKey;
- (NSEnumerator *)keyEnumerator; // NSMapTable has no allKeys (v0.1.2 formal-SDK build error)
@property (readonly) NSUInteger count;
@end

@interface NSNotification : NSObject
- (NSString *)name;
@end
@interface NSNotificationCenter : NSObject
+ (id)defaultCenter;
- (void)addObserver:(id)observer selector:(SEL)aSelector name:(NSString *)aName object:(id)anObject;
@end
extern NSString *const UIApplicationDidFinishLaunchingNotification;
extern NSString *const UIApplicationDidBecomeActiveNotification;

@interface NSUserDefaults : NSObject
+ (id)standardUserDefaults;
- (id)objectForKey:(NSString *)defaultName;
- (void)setObject:(id)value forKey:(NSString *)defaultName;
- (BOOL)boolForKey:(NSString *)defaultName;
- (float)floatForKey:(NSString *)defaultName;
- (NSInteger)integerForKey:(NSString *)defaultName;
- (void)setBool:(BOOL)value forKey:(NSString *)defaultName;
- (void)setFloat:(float)value forKey:(NSString *)defaultName;
- (void)setInteger:(NSInteger)value forKey:(NSString *)defaultName;
- (BOOL)synchronize;
@end

void NSLog(NSString *format, ...);
double CACurrentMediaTime(void);

@interface NSBundle : NSObject
+ (id)mainBundle;
- (NSString *)bundleIdentifier;
- (NSString *)bundlePath;
@end

// QuartzCore (subset)
@interface CALayer : NSObject
@property CGFloat cornerRadius;
@property CGFloat borderWidth;
@property CGColorRef borderColor;
@property BOOL masksToBounds;
@end

// UIKit (subset)
typedef NSUInteger UIControlState;
typedef NSUInteger UIControlEvents;
enum { UIControlStateNormal = 0 };
enum { UIControlEventTouchUpInside = 1 << 6, UIControlEventValueChanged = 1 << 12 };
typedef NSInteger UIButtonType;
enum { UIButtonTypeCustom = 0, UIButtonTypeSystem = 1 };
typedef NSInteger NSTextAlignment;
enum { NSTextAlignmentLeft = 0, NSTextAlignmentCenter = 1, NSTextAlignmentRight = 2 };
typedef NSInteger UIGestureRecognizerState;
enum { UIGestureRecognizerStatePossible = 0, UIGestureRecognizerStateBegan = 1,
       UIGestureRecognizerStateChanged = 2, UIGestureRecognizerStateEnded = 3,
       UIGestureRecognizerStateCancelled = 4 };
typedef NSInteger UIModalPresentationStyle;
enum { UIModalPresentationFullScreen = 0, UIModalPresentationPageSheet = 1 };

@interface UIColor : NSObject
+ (id)whiteColor;
+ (id)blackColor;
+ (id)clearColor;
+ (id)systemBlueColor;
+ (id)systemBackgroundColor;
+ (id)secondarySystemBackgroundColor;
+ (id)tertiarySystemBackgroundColor;
+ (id)labelColor;
+ (id)secondaryLabelColor;
+ (id)separatorColor;
+ (id)colorWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha;
@property (readonly) CGColorRef CGColor;
@end

@interface UIFont : NSObject
+ (id)systemFontOfSize:(CGFloat)fontSize;
+ (id)boldSystemFontOfSize:(CGFloat)fontSize;
@end

@interface UIGestureRecognizer : NSObject
- (id)initWithTarget:(id)target action:(SEL)action;
@property (readonly) UIGestureRecognizerState state;
@property BOOL cancelsTouchesInView;
@end
@interface UIPanGestureRecognizer : UIGestureRecognizer
- (CGPoint)translationInView:(UIView *)view;
- (void)setTranslation:(CGPoint)translation inView:(UIView *)view;
@end

@interface UIView : NSObject
- (id)initWithFrame:(CGRect)frame;
@property CGRect frame;
@property (readonly) CGRect bounds;
@property CGPoint center;
@property NSInteger tag;
@property (getter=isHidden) BOOL hidden;
@property CGFloat alpha;
@property (retain) UIColor *backgroundColor;
@property (readonly) CALayer *layer;
@property (readonly) NSArray *subviews;
@property (readonly) UIView *superview;
@property (getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
- (void)addSubview:(UIView *)view;
- (void)removeFromSuperview;
- (void)addGestureRecognizer:(UIGestureRecognizer *)gestureRecognizer;
- (void)bringSubviewToFront:(UIView *)view;
- (UIView *)viewWithTag:(NSInteger)tag;
@end

@interface UILabel : UIView
@property (retain) NSString *text;
@property (retain) UIFont *font;
@property (retain) UIColor *textColor;
@property NSTextAlignment textAlignment;
@property NSInteger numberOfLines;
@end

@interface UIControl : UIView
- (void)addTarget:(id)target action:(SEL)action forControlEvents:(UIControlEvents)controlEvents;
@property (getter=isEnabled) BOOL enabled;
@end

@interface UISlider : UIControl
@property float value;
@property float minimumValue;
@property float maximumValue;
@property (getter=isContinuous) BOOL continuous;
@end

@interface UISwitch : UIControl
@property (getter=isOn) BOOL on; // real getter is isOn, not on (v0.1.1 crash)
- (void)setOn:(BOOL)on animated:(BOOL)animated;
@end

@interface UIButton : UIControl
+ (id)buttonWithType:(UIButtonType)buttonType;
- (void)setTitle:(NSString *)title forState:(UIControlState)state;
- (void)setTitleColor:(UIColor *)color forState:(UIControlState)state;
@property (readonly) UILabel *titleLabel;
@end

@interface UIScrollView : UIView
@property CGSize contentSize;
@property CGPoint contentOffset;
@property BOOL alwaysBounceVertical;
@end

@interface UIViewController : NSObject
@property (retain) UIView *view;
@property (readonly) UIViewController *presentedViewController;
@property UIModalPresentationStyle modalPresentationStyle;
- (void)viewDidLoad;
- (void)viewDidLayoutSubviews;
- (void)presentViewController:(UIViewController *)viewControllerToPresent animated:(BOOL)flag completion:(void (^)(void))completion;
- (void)dismissViewControllerAnimated:(BOOL)flag completion:(void (^)(void))completion;
@end

@interface UIWindow : UIView
@property (readonly) BOOL isKeyWindow;
@property (retain) UIViewController *rootViewController;
@end

@interface UIScene : NSObject
@end
@interface UIWindowScene : UIScene
@property (readonly) NSArray *windows;
@end

@interface UIApplication : NSObject
+ (id)sharedApplication;
@property (readonly) NSSet *connectedScenes;
@property (readonly) NSArray *windows;
@end

// AVFoundation (subset)
typedef NSInteger AVAudioUnitEQFilterType;
enum { AVAudioUnitEQFilterTypeParametric = 0 };
typedef NSInteger AVAudioUnitReverbPreset;

@interface AVAudioFormat : NSObject
@end

@interface AVAudioNode : NSObject
@property (readonly) AVAudioEngine *engine;
@end
@interface AVAudioUnit : AVAudioNode
@end
@interface AVAudioUnitEffect : AVAudioUnit
@property BOOL bypass;
@end

@interface AVAudioUnitEQFilterParameters : NSObject
@property AVAudioUnitEQFilterType filterType;
@property float frequency;
@property float bandwidth;
@property float gain;
@property BOOL bypass;
@end

@interface AVAudioUnitEQ : AVAudioUnitEffect
- (id)initWithNumberOfBands:(NSUInteger)numberOfBands;
@property (readonly) NSArray *bands;
@property float globalGain;
@end

@interface AVAudioUnitReverb : AVAudioUnitEffect
- (void)loadFactoryPreset:(AVAudioUnitReverbPreset)preset;
@property float wetDryMix;
@end

@interface AVAudioUnitDelay : AVAudioUnitEffect
@property NSTimeInterval delayTime;
@property float feedback;
@property float lowPassCutoff;
@property float wetDryMix;
@end

@interface AVAudioMixerNode : AVAudioNode
@property float outputVolume;
@property float pan;
@end

@interface AVAudioEngine : NSObject
@property (readonly) AVAudioMixerNode *mainMixerNode;
@property (readonly) AVAudioNode *inputNode;
@property (readonly) AVAudioNode *outputNode;
@property (readonly) BOOL isRunning;
- (void)attachNode:(AVAudioNode *)node;
- (void)detachNode:(AVAudioNode *)node;
- (void)connect:(AVAudioNode *)node1 to:(AVAudioNode *)node2 format:(AVAudioFormat *)format;
@end
