/*
 * Edge-profile math adapted from NotificationPlatterGlass 0.2.2
 * NPGGlassPlatterView.m (ning682/NotificationPlatterGlass,
 * commit 54d9429c49c245fe32b87a99e428184171f26789).
 * This file intentionally contains edge shade/glow only; it does not draw or
 * replace any keyboard material. The original project shipped without a
 * separate license file; retain this attribution and verify upstream terms.
 */
#pragma once
#include <math.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>

typedef struct { uint8_t shadeAlpha, glowValue; } NGGlassPlatterEdgePixel;

static inline CGFloat NGGlassPlatterCoverage(CGFloat distance, CGFloat nx, CGFloat ny) {
    CGFloat major=MAX(fabs(nx),fabs(ny)), minor=MIN(fabs(nx),fabs(ny)), outer=(major+minor)/2.0, off=fabs(distance);
    if(off>=outer) return distance<0 ? 1 : 0;
    if(off<=(major-minor)/2.0 || minor<0.0001) return MIN(MAX(0.5-distance/major,0),1);
    CGFloat tail=outer-off,area=tail*tail/(2.0*major*minor);
    return distance<0 ? 1-area : area;
}

static inline NGGlassPlatterEdgePixel NGGlassPlatterMakeEdgePixel(
    CGFloat dx, CGFloat dy, CGFloat qx, CGFloat qy, CGFloat radius,
    CGFloat widthScale, CGFloat lightScale, BOOL dark, const CGFloat *profile,
    NSInteger profileCount) {
    CGFloat ox=MAX(qx,0),oy=MAX(qy,0),len=sqrt(ox*ox+oy*oy);
    CGFloat dist=len+MIN(MAX(qx,qy),0)-radius,nx=0,ny=dy<0?-1:1;
    if(len>0.0001){nx=(dx<0?-1:1)*ox/len;ny=(dy<0?-1:1)*oy/len;}
    else if(qx>qy) { nx=dx<0?-1:1;ny=0; }
    CGFloat side=pow(nx*nx,3),vertical=pow(ny*ny,0.8),shade=0,glow=0;
    CGFloat inside=NGGlassPlatterCoverage(dist,nx,ny);
    CGFloat near=NGGlassPlatterCoverage(dist-widthScale,nx,ny);
    CGFloat far=NGGlassPlatterCoverage(dist-2.0*widthScale,nx,ny);
    CGFloat firstBand=dark?(0.70*side):(0.12+0.23*side);
    CGFloat secondBand=dark?(0.34*side):(0.06+0.11*side);
    shade=(near-inside)*firstBand+(far-near)*secondBand;
    if(inside>0){
        CGFloat depth=MAX(-dist,0),p=depth/MAX(widthScale,0.1)-0.5,gl=0;
        if(p<profileCount-1){
            if(p<=0)gl=profile[0];
            else {NSInteger i=(NSInteger)p;CGFloat f=p-i;gl=profile[i]+(profile[i+1]-profile[i])*f;}
        }
        glow=gl*vertical*inside*lightScale*2.00;
        if(ny<0)shade+=0.016*exp(-pow((depth-33*widthScale)/(18*widthScale),2))*ny*ny*inside;
        shade+=0.021*exp(-pow(depth/(35*widthScale),2))*nx*nx*inside;
    }
    NGGlassPlatterEdgePixel pixel;
    pixel.shadeAlpha=(uint8_t)(MIN(MAX(shade*lightScale*1.15,0),1)*255);
    pixel.glowValue=(uint8_t)(MIN(MAX(glow,0),255));
    return pixel;
}

static inline void NGGlassPlatterWriteEdgePixel(NGGlassPlatterEdgePixel pixel,
    uint8_t *shadeBytes,uint8_t *glowBytes,size_t offset) {
    shadeBytes[offset+3]=pixel.shadeAlpha;
    glowBytes[offset]=pixel.glowValue;glowBytes[offset+1]=pixel.glowValue;
    glowBytes[offset+2]=pixel.glowValue;glowBytes[offset+3]=pixel.glowValue;
}

// Production raster loop from NPG 0.2.2, with bounded raw buffers rather than
// Foundation allocations. Coordinates are physical pixel centers. No tint.
static inline BOOL NGGlassPlatterRender(int w,int h,CGFloat cx,CGFloat cy,
    CGFloat halfW,CGFloat halfH,CGFloat radius,CGFloat widthScale,CGFloat lightScale,
    BOOL dark,uint8_t *shadeBytes,uint8_t *glowBytes) {
    if(w<=0 || h<=0 || !shadeBytes || !glowBytes) return NO;
    static const CGFloat darkProfile[]={53,38,25,10,8,7,6,5,4,4,3,3,2,2,2,1,1};
    static const CGFloat lightProfile[]={43,30,17,6,4,3,2,2,1,1};
    const CGFloat *profile=dark?darkProfile:lightProfile;
    NSInteger count=dark?17:10;
    CGFloat straightHalfWidth=halfW-radius;
    // Horizontal flat runs and exact X symmetry reduce repeated pow/exp calls.
    BOOL symmetric=(2*cx==(CGFloat)w);
    for(int y=0;y<h;y++) {
        CGFloat dy=y+0.5-cy,qy=fabs(dy)-(halfH-radius);
        int limit=symmetric?(w+1)/2:w;
        NGGlassPlatterEdgePixel flat={0,0};BOOL flatReady=NO;
        for(int x=0;x<limit;x++) {
            CGFloat dx=x+0.5-cx,qx=fabs(dx)-straightHalfWidth;
            // Conservative zero core: original 8-bit output truncates to zero.
            if(qx < -60*widthScale && qy < -60*widthScale) continue;
            NGGlassPlatterEdgePixel p;
            if(qx<=MIN(qy,0)) {
                if(!flatReady) {
                    flat=NGGlassPlatterMakeEdgePixel(0,dy,MIN(qy,0)-1,qy,
                        radius,widthScale,lightScale,dark,profile,count);
                    flatReady=YES;
                }
                p=flat;
            } else p=NGGlassPlatterMakeEdgePixel(dx,dy,qx,qy,radius,widthScale,
                lightScale,dark,profile,count);
            size_t off=((size_t)y*(size_t)w+(size_t)x)*4;
            NGGlassPlatterWriteEdgePixel(p,shadeBytes,glowBytes,off);
            if(symmetric && w-1-x!=x)
                NGGlassPlatterWriteEdgePixel(p,shadeBytes,glowBytes,
                    ((size_t)y*(size_t)w+(size_t)(w-1-x))*4);
        }
    }
    return YES;
}
