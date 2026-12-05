#import "UIKit/UIKit.h"
#import <dispatch/dispatch.h>

@implementation UIColor
+ (instancetype)clearColor {
    static UIColor *clear; static dispatch_once_t once;
    dispatch_once(&once, ^{ clear=[self new]; }); return clear;
}
@end
@implementation UIImage @end
@implementation UIView {
    CALayer *_layer;
    NSMutableArray<UIView *> *_children;
    __weak UIView *_parent;
    NSUInteger _needsLayoutCalls;
}
- (instancetype)init {
    if ((self=[super init])) {
        _layer=[CALayer layer]; _children=[NSMutableArray new];
        _userInteractionEnabled=YES;
    } return self;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self=[self init])) self.frame=frame; return self;
}
- (CALayer *)layer { return _layer; }
- (CGRect)frame { return _layer.frame; }
- (void)setFrame:(CGRect)value { _layer.frame=value; }
- (CGRect)bounds { return _layer.bounds; }
- (void)setBounds:(CGRect)value { _layer.bounds=value; }
- (BOOL)isHidden { return _layer.hidden; }
- (void)setHidden:(BOOL)value { _layer.hidden=value; }
- (UIView *)superview { return _parent; }
- (NSArray<UIView *> *)subviews { return [_children copy]; }
- (UIWindow *)window {
    return [self isKindOfClass:UIWindow.class] ? (UIWindow *)self : _parent.window;
}
- (void)addSubview:(UIView *)view {
    NSCAssert(view!=self, @"self parenting"); [view removeFromSuperview];
    [_children addObject:view]; view->_parent=self; [_layer addSublayer:view.layer];
}
- (void)removeFromSuperview {
    UIView *parent=_parent;
    if (!parent) return;
    [parent->_children removeObjectIdenticalTo:self];
    _parent=nil; [_layer removeFromSuperlayer];
}
- (void)layoutSubviews {}
- (void)setNeedsLayout { _needsLayoutCalls++; }
- (NSUInteger)needsLayoutCalls { return _needsLayoutCalls; }
- (BOOL)isDescendantOfView:(UIView *)view {
    for (UIView *p=self; p; p=p.superview) if (p==view) return YES;
    return NO;
}
- (CGRect)convertRect:(CGRect)rect toView:(UIView *)view {
    // Fixture geometry uses translation only, with zero-origin bounds.
    for (UIView *p=self; p; p=p.superview) {
        rect.origin.x+=p.frame.origin.x-p.bounds.origin.x;
        rect.origin.y+=p.frame.origin.y-p.bounds.origin.y;
    }
    for (UIView *p=view; p; p=p.superview) {
        rect.origin.x-=p.frame.origin.x-p.bounds.origin.x;
        rect.origin.y-=p.frame.origin.y-p.bounds.origin.y;
    }
    return rect;
}
@end
@implementation UIWindow @end
@implementation UIImageView @end
@implementation UICollectionViewCell @end
