#pragma once
#import "NotificationGlassNamespace.h"
#import <UIKit/UIKit.h>

@interface NPGGlassPlatterView : UIView
@property(nonatomic) CGFloat glassCornerRadius;
@property(nonatomic) NSInteger blurStyleIndex;
@property(nonatomic) CGFloat blurIntensity;
@property(nonatomic) CGFloat blurOpacity;
@property(nonatomic) CGFloat edgeBrightness;
@property(nonatomic) CGFloat edgeThickness;
@property(nonatomic) NSUInteger notificationStackDepth;
@end
