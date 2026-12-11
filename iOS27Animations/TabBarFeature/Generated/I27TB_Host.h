#pragma once
#import <UIKit/UIKit.h>
#import "I27TB_TabBarIntegration.h"

NS_ASSUME_NONNULL_BEGIN
NSArray<UIView *> * _Nullable I27TBSystemTabControls(UITabBar *bar, NSInteger expectedCount);
NSString * _Nullable I27TBSystemTabButtonTitle(UIView *control, NSString * _Nullable badgeValue);
BOOL I27TBSystemTabImageIsVisible(UIImage * _Nullable image);
UIImage * _Nullable I27TBSystemTabButtonImage(UIView *control);
UIImage * _Nullable I27TBSystemTabBarIconForTab(UITabBar *bar, UIView *control, NSInteger index, NSInteger count);
UIImage * _Nullable I27TBSystemTabBarIconForState(UITabBar *bar, UIView *control, NSInteger index, NSInteger count, BOOL selected);
NSString * _Nullable I27TBSystemTabBadgeValue(UITabBar *bar, UIView *control, NSInteger index);
BOOL I27TBSystemTabItemIsSearch(UITabBarItem *item, UIView *control, NSString * _Nullable title);
UIView *I27TBSystemTabCreateSearchButton(void (^onTap)(void));
void I27TBSystemTabConfigureSearchButton(UIView *button,
                                      UIImage * _Nullable icon,
                                      UIImage * _Nullable selectedIcon,
                                      NSString * _Nullable title,
                                      NSString * _Nullable accessibilityLabel,
                                      NSString * _Nullable badge,
                                      UIColor * _Nullable badgeColor,
                                      UIColor *selectedTint,
                                      UIColor *unselectedTint,
                                      BOOL selected,
                                      BOOL enabled,
                                      BOOL dark,
                                      UIUserInterfaceStyle overrideStyle);
void I27TBSystemTabTeardownSearchButton(UIView *button);
BOOL I27TBSystemTabIsQQHost(void);
BOOL I27TBSystemTabIsDouyinHost(void);
BOOL I27TBSystemTabIsDouyinBar(UITabBar *bar);
UIView * _Nullable I27TBSystemTabDouyinPlusButton(UITabBar *bar);
BOOL I27TBActivateDouyinPlusButton(UITabBar *bar);
UIImage * _Nullable I27TBSystemTabDouyinTextIcon(UITabBar *bar, NSString * _Nullable title);
UIImage * _Nullable I27TBSystemTabDouyinPlusIcon(UITabBar *bar);
UIColor *I27TBSystemTabDouyinTintColor(BOOL selected, BOOL dark);
void I27TBSystemTabStyleDouyinGlass(UIView *glass, BOOL dark);
void I27TBSystemTabRegisterDouyinBar(UITabBar * _Nullable bar);
void I27TBSystemTabAttachDouyinSameTabTap(UIView *glass,
                                       UITabBar *bar,
                                       NSInteger (^selectedIndexProvider)(void),
                                       BOOL (^isDraggingProvider)(void));
UIView * _Nullable I27TBSystemTabSecondaryHostView(UITabBar *bar);
UIView * _Nullable I27TBSystemTabPreferredHostView(UITabBar *bar);
NSInteger I27TBSystemTabTransitionState(UITabBar *bar);
BOOL I27TBSystemTabSecondaryHidden(UITabBar *bar);
UIUserInterfaceStyle I27TBSystemTabEffectiveStyle(UITabBar *bar, UIUserInterfaceStyle baseStyle);
NSUInteger I27TBSystemTabQQThemeRevision(void);
void I27TBSystemTabBumpQQThemeRevision(void);
NSArray<NSString *> *I27TBSystemTabHostThemeNotificationNames(void);
UIColor *I27TBSystemTabPreferredSelectedTint(UITabBar *bar, UIUserInterfaceStyle effectiveStyle, UIView * _Nullable selectedControl);
UIColor * _Nullable I27TBSystemTabPreferredUnselectedTint(UITabBar *bar, UIUserInterfaceStyle effectiveStyle);
void I27TBSystemTabSyncSecondaryMask(UITabBar *bar, BOOL presented);
BOOL I27TBSystemTabControlSelected(UIView *control);
BOOL I27TBSystemTabControlEnabled(UIView *control);
NSInteger I27TBSystemTabSelectedIndex(UITabBar *bar, NSArray<UIView *> *controls);
BOOL I27TBActivateSystemTabControl(UITabBar *bar, UIView *control, NSInteger index);
void I27TBSystemTabCaptureBegin(void);
void I27TBSystemTabCaptureEnd(void);
BOOL I27TBSystemTabIsCapturing(void);
void I27TBSystemTabNote(NSString *reason, UITabBar * _Nullable bar);
NSString * _Nullable I27TBTabResourceBundlePath(void);
void I27TBSystemTabWatchBarLayer(UITabBar *bar, CALayer *mask);
void I27TBSystemTabUnwatchBarLayer(UITabBar *bar);
NS_ASSUME_NONNULL_END
