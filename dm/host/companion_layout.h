// Layout of the companion's SwiftUI surface: the full-size companion owns the lower band; controls float above its content.
#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <math.h>
typedef struct { CGFloat left,right,bottom; } dm_companion_dock_insets;
static inline CGFloat dm_companion_rail_width(CGFloat width) {
    if(!isfinite(width)||width<=0)return 0;
    return fmin(width/3,fmin(128,fmax(68,width*.16)));
}
// Rendering and controller placement share these physical columns. The body
// keeps the manifest's aspect inside the centre; its background still bleeds to
// the panel edges and the footer remains full width.
typedef struct {
    CGRect body,footer,nav_art,nav_controls,content;
    CGFloat body_scale,nav_scale;
    CGPoint body_offset,nav_offset;
} dm_companion_surface_layout;
// The manifest's wide alternate canvas (`canvas_wide`): chosen only when it is itself wider in aspect than the
// default canvas and the pane's aspect is strictly above the geometric mean of both canvases' aspects; ties keep
// the default. Writes the chosen canvas width to *width and returns 1 for the alternate, 0 for the default.
static inline int dm_companion_canvas_pick(double pw,double ph,double dw,double dh,double aw,double ah,double *width) {
    if(width)*width=dw;
    if(!(isfinite(pw)&&isfinite(ph)&&isfinite(dw)&&isfinite(dh)&&isfinite(aw)&&isfinite(ah))||pw<=0||ph<=0||dw<=0||dh<=0||aw<=0||ah<=0)return 0;
    if(aw*dh<=ah*dw)return 0;
    if(pw*dh>ph*dw&&pw*pw*dh*ah>ph*ph*dw*aw){if(width)*width=aw;return 1;}
    return 0;
}
static inline dm_companion_surface_layout dm_companion_surface_make_safe(CGSize size,int controls,dm_companion_dock_insets dock,CGFloat canvas_width) {
    dm_companion_surface_layout p={0};
    if(!isfinite(size.width)||!isfinite(size.height)||size.width<=0||size.height<=0)return p;
    CGFloat canvas=(isfinite(canvas_width)&&canvas_width>0)?canvas_width:1240;
    CGFloat bottom=fmin(size.height,fmax(0,dock.bottom));
    CGFloat rail=controls?dm_companion_rail_width(size.width):0;
    // A standing phone's panel is taller than it is wide: the body takes the whole panel and the
    // content fits the canvas inside it above the footer, so the picture keeps its shape and no
    // authored widget is cropped. A wide panel keeps the fitted square between the rails.
    const int standing=size.height>size.width;
    if(standing){
        // The bar is the canvas's own dock row: 114 of the canvas's 1082 points (968 body + 114
        // dock, which overlap by 2: the art's top edge sits at 966 and the canvas foot at 1080)
        // scale with the body, so the bar keeps the ratio the page was authored with. The home
        // indicator's strip is added below it; the bar's background and hit area still run to
        // the screen's foot.
        CGFloat scale=fmax(.001,fmin(size.width/canvas,(size.height-bottom)/1082.0));
        CGFloat nav_top=fmax(0,size.height-bottom-114*scale),nav_height=size.height-nav_top;
        p.body=CGRectMake(0,0,size.width,size.height);
        p.footer=CGRectMake(0,nav_top,size.width,nav_height);
        p.nav_scale=scale;
        // The art window carries the selected tab's capsule (canvas 952..1080, 128). Like a wide
        // panel's bar, it centres in the footer's whole height, so the icons and labels stay clear
        // of the content above and keep the same room above and below, the home indicator's strip
        // included. The window's own middle (1016) is what the canvas is placed by.
        CGFloat nav_w=canvas*scale,nav_h=128*scale,nav_x=(size.width-nav_w)/2;
        p.nav_art=CGRectMake(nav_x,nav_top+(nav_height-nav_h)/2,nav_w,nav_h);
        p.nav_controls=p.footer;
        p.nav_offset=CGPointMake(nav_x,CGRectGetMidY(p.nav_art)-1016*scale);
        // The footer is drawn over the body and takes its touches, so the content stops at the
        // bar's top edge: no widget is hidden under the bar or unreachable there.
        p.content=CGRectMake(0,0,size.width,nav_top);
    }else{
        // The authored dock runs from its artwork's top edge (966) to the foot of the selected tab
        // (1080); the icons and their labels sit inside that strip.
        CGFloat art_height=128,gesture_edge=fmin(bottom,11);
        CGFloat square=fmin(size.width,size.height);
        CGFloat h=size.height-square;
        if(h<24){h=fmin(size.height,44+gesture_edge);square=size.height-h;}
        p.body=CGRectMake((size.width-square)/2,0,square,square);
        CGFloat padding=fmin(11,fmax(1.5,fmin(bottom*.31,11))),target_scale=fmin(.62,size.width/canvas);
        // The bar owns its old strip plus the home-indicator strip: its background and hit area run to the screen's
        // bottom edge. A wide panel's body keeps its square, so the extra height comes from its empty lower band.
        CGFloat plate=fmin(size.height,fmax(h,fmax(44+gesture_edge,art_height*target_scale+2*padding)));
        CGFloat nav_top=fmax(0,size.height-bottom-plate),nav_height=size.height-nav_top;
        p.footer=CGRectMake(0,nav_top,size.width,nav_height);
        p.nav_scale=fmax(.001,fmin(target_scale,fmax(0,plate-2*padding)/art_height));
        // The bar runs the screen's full width and centres in the footer's whole height, so the
        // artwork covers the icons and labels and the strip does not sit above an empty band.
        CGFloat nav_w=fmin(size.width,canvas*p.nav_scale),nav_h=fmin(plate,art_height*p.nav_scale);
        CGFloat nav_x=(size.width-nav_w)/2;
        p.nav_art=CGRectMake(nav_x,nav_top+(nav_height-nav_h)/2,nav_w,nav_h);
        p.nav_controls=CGRectMake(nav_x,nav_top,nav_w,nav_height);
        p.nav_offset=CGPointMake(nav_x,CGRectGetMidY(p.nav_art)-1019.5*p.nav_scale);
        p.content=CGRectMake(p.body.origin.x+rail,0,fmax(1,p.body.size.width-2*rail),p.body.size.height);
    }
    p.body_scale=fmax(.001,fmin(p.content.size.width/canvas,p.content.size.height/968));
    p.body_offset=CGPointMake(CGRectGetMidX(p.content)-canvas/2*p.body_scale,CGRectGetMidY(p.content)-484*p.body_scale);
    return p;
}
