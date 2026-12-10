#pragma once
#include "GlassPlatterEdges.h"

// Same edge profile as NPG; only user-selected superellipse corner geometry
// differs. Shape 2 delegates unchanged to the frozen circular renderer.
static inline BOOL NGKeyboardRenderEdges(int w,int h,CGFloat cx,CGFloat cy,
    CGFloat halfW,CGFloat halfH,CGFloat radius,CGFloat widthScale,CGFloat lightScale,
    BOOL dark,uint8_t *shade,uint8_t *glow,CGFloat shape) {
    if(shape<=2 || radius<=0)
        return NGGlassPlatterRender(w,h,cx,cy,halfW,halfH,radius,widthScale,lightScale,dark,shade,glow);
    if(w<=0 || h<=0 || !shade || !glow || !isfinite(shape) || shape>5)return NO;
    static const CGFloat darkProfile[]={53,38,25,10,8,7,6,5,4,4,3,3,2,2,2,1,1};
    static const CGFloat lightProfile[]={43,30,17,6,4,3,2,2,1,1};
    const CGFloat *profile=dark?darkProfile:lightProfile;NSInteger count=dark?17:10;
    BOOL symmetric=(2*cx==(CGFloat)w);
    int limit=symmetric?(w+1)/2:w;
    for(int y=0;y<h;y++)for(int x=0;x<limit;x++){
        CGFloat dx=x+0.5-cx,dy=y+0.5-cy;
        CGFloat qx=fabs(dx)-(halfW-radius),qy=fabs(dy)-(halfH-radius);
        if(qx < -60*widthScale && qy < -60*widthScale)continue;
        NGGlassPlatterEdgePixel p;
        if(qx>0 && qy>0){
            CGFloat n=pow(pow(qx,shape)+pow(qy,shape),1/shape);
            CGFloat gx=pow(qx/n,shape-1),gy=pow(qy/n,shape-1),length=hypot(gx,gy);
            CGFloat distance=(n-radius)/length,nx=gx/length,ny=gy/length;
            // Encode the measured distance/normal for the unchanged light model.
            CGFloat r=radius+fabs(distance)+1,len=r+distance;
            p=NGGlassPlatterMakeEdgePixel(dx,dy,nx*len,ny*len,r,widthScale,lightScale,dark,profile,count);
        } else p=NGGlassPlatterMakeEdgePixel(dx,dy,qx,qy,radius,widthScale,lightScale,dark,profile,count);
        NGGlassPlatterWriteEdgePixel(p,shade,glow,((size_t)y*w+x)*4);
        if(symmetric && w-1-x!=x)NGGlassPlatterWriteEdgePixel(p,shade,glow,((size_t)y*w+(w-1-x))*4);
    }
    return YES;
}
