#pragma once
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>

// Candidate-only UIKit surface. Foundation, CALayer and ObjC runtime are real.
@interface UIColor : NSObject
+ (instancetype)clearColor;
@end
@interface UIImage : NSObject @end
@class UIWindow;
@interface UIView : NSObject
@property(nonatomic) CGRect frame;
@property(nonatomic) CGRect bounds;
@property(nonatomic,getter=isHidden) BOOL hidden;
@property(nonatomic,getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
@property(nonatomic,strong) UIColor *backgroundColor;
@property(nonatomic,readonly) CALayer *layer;
@property(nonatomic,readonly,weak) UIView *superview;
@property(nonatomic,readonly) NSArray<UIView *> *subviews;
@property(nonatomic,readonly) UIWindow *window;
@property(nonatomic,readonly) NSUInteger needsLayoutCalls;
- (instancetype)initWithFrame:(CGRect)frame;
- (void)addSubview:(UIView *)view;
- (void)removeFromSuperview;
- (void)layoutSubviews;
- (void)setNeedsLayout;
- (BOOL)isDescendantOfView:(UIView *)view;
- (CGRect)convertRect:(CGRect)rect toView:(UIView *)view;
@end
@interface UIWindow : UIView @end
@interface UIImageView : UIView @end
@interface UICollectionViewCell : UIView @end
