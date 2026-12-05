#pragma once
// Included after NGKeyboardEdgeState. Never moves keys/candidates or changes
// layout. Only the explicit corner controls opt into this reversible clipping.
static CGPathRef NGCreateKeyboardContour(CGRect rect,CGFloat radius,CGFloat shape) CF_RETURNS_RETAINED;
static CGPathRef NGCreateKeyboardContour(CGRect rect,CGFloat radius,CGFloat shape) {
    radius=MIN(MAX(radius,0),MIN(rect.size.width,rect.size.height)/2);
    if(shape<=2 || radius<=0)return CGPathCreateWithRoundedRect(rect,radius,radius,NULL);
    CGMutablePathRef path=CGPathCreateMutable();
    CGFloat x=CGRectGetMinX(rect),y=CGRectGetMinY(rect),w=rect.size.width,h=rect.size.height;
    CGPoint centers[4]={CGPointMake(x+w-radius,y+radius),CGPointMake(x+w-radius,y+h-radius),
        CGPointMake(x+radius,y+h-radius),CGPointMake(x+radius,y+radius)};
    CGPathMoveToPoint(path,NULL,x+radius,y);
    for(NSUInteger corner=0;corner<4;corner++){
        for(NSUInteger i=0;i<=64;i++){
            CGFloat angle=(-M_PI_2+corner*M_PI_2)+(M_PI_2*i/64);
            CGFloat c=cos(angle),s=sin(angle);
            CGFloat px=centers[corner].x+copysign(pow(fabs(c),2/shape),c)*radius;
            CGFloat py=centers[corner].y+copysign(pow(fabs(s),2/shape),s)*radius;
            CGPathAddLineToPoint(path,NULL,px,py);
        }
    }
    CGPathCloseSubpath(path);return path;
}
