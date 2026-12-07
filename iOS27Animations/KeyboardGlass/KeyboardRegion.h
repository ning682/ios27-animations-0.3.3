#pragma once
// Read-only region resolution. UIInputSetHostView can fill the entire display;
// its class name/bounds alone are never evidence of a visible keyboard.
static BOOL NGKeyboardWindow(UIWindow *window) {
    if(!window)return NO;
    const char *name=class_getName([window class]);
    return name && (strstr(name,"Keyboard")!=NULL || strstr(name,"TextEffects")!=NULL);
}
static BOOL NGVisibleKeyboardRegion(UIView *host,CGRect *result) {
    UIWindow *window=host.window;
    CGRect viewport=window.bounds;
    if(!window || !NGKeyboardWindow(window) || CGRectIsEmpty(viewport) ||
       !isfinite(viewport.size.width) || !isfinite(viewport.size.height) ||
       !NGBackdropClass)return NO;
    UIView *ancestor=host;
    NSUInteger ancestorDepth=0;
    for(;ancestor && ancestorDepth<32;ancestor=ancestor.superview,ancestorDepth++){
        if(ancestor.hidden || !isfinite(ancestor.alpha) || ancestor.alpha<=0.01)return NO;
        if(ancestor==window)break;
    }
    if(ancestor!=window)return NO;
    // A layer has no hit target. In particular we never create/reparent a view,
    // set a host/window mask, or change userInteractionEnabled here.
    // Use BFS so shallow UIKBBackdropView containers are always visited before
    // hundreds of deep keycap/candidate subviews; never discard a verified
    // backdrop merely because deep key subtrees exceed the visit budget.
    CGRect backgrounds=CGRectNull;
    NSMutableArray<UIView *> *queue=[NSMutableArray arrayWithObject:host];
    NSUInteger head=0,visited=0;
    while(head<queue.count && visited++<1024){
        UIView *view=queue[head++];
        if(view.hidden || !isfinite(view.alpha) || view.alpha<=0.01)continue;
        if(view!=host && NGInputHostClass && [view isKindOfClass:NGInputHostClass])continue;
        if([view isKindOfClass:NGBackdropClass]){
            CGRect rect=[view.layer convertRect:view.bounds toLayer:host.layer];
            if(!CGRectIsEmpty(rect) && !CGRectIsInfinite(rect) &&
               isfinite(rect.origin.x) && isfinite(rect.origin.y) &&
               isfinite(rect.size.width) && isfinite(rect.size.height))
                backgrounds=CGRectIsNull(backgrounds)?rect:CGRectUnion(backgrounds,rect);
            continue;
        }
        if(queue.count<1024)[queue addObjectsFromArray:view.subviews];
    }
    // No visible native keyboard background found: fail closed.
    if(CGRectIsNull(backgrounds))return NO;
    CGRect region=CGRectIntersection(backgrounds,host.bounds);
    if(CGRectIsNull(region) || CGRectIsEmpty(region) || CGRectIsInfinite(region))return NO;
    CGRect screen=[host.layer convertRect:region toLayer:window.layer];
    if(CGRectIsInfinite(screen) ||
       !isfinite(screen.origin.x) || !isfinite(screen.origin.y) ||
       !isfinite(screen.size.width) || !isfinite(screen.size.height))return NO;
    // Reject every full-screen/stale background, including on lock screen.
    // A missing/hidden/off-screen keyboard must remove the old perimeter.
    if(screen.size.width<80 || screen.size.height<50 ||
       screen.size.width>viewport.size.width+1 ||
       screen.size.height>viewport.size.height*0.75 ||
       CGRectGetMinX(screen)<CGRectGetMinX(viewport)-1 ||
       CGRectGetMinY(screen)<CGRectGetMinY(viewport)-1 ||
       CGRectGetMaxX(screen)>CGRectGetMaxX(viewport)+1 ||
       CGRectGetMaxY(screen)>CGRectGetMaxY(viewport)+1)return NO;
    *result=region;return YES;
}
