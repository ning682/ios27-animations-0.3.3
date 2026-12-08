#pragma once
#import <UIKit/UIKit.h>
#import "I27TB_TabBarIntegration.h"

NS_ASSUME_NONNULL_BEGIN
NSArray<UIView *> * _Nullable I27TBSystemTabControls(UITabBar *bar, NSInteger expectedCount);
NSString * _Nullable I27TBSystemTabButtonTitle(UIView *control, NSString * _Nullable badgeValue);
BOOL I27TBSystemTabImageIsVisible(UIImage * _Nullable image);
UIImage * _Nullable I27TBSystemTabButtonImage(UIView *control);
UIImage * _Nullable I27TBSystemTabBarIconForTab(UITabBar *bar, UIView *control, NSInteger index, NSInteger count);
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