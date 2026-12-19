#include <metal_stdlib>
using namespace metal;

struct ArtworkVertex { float4 p [[position]]; float2 uv; };
struct ArtworkParams {
    float4 size, movement, style, bands;
    float4 primary, secondary, accent, shadow;
};
vertex ArtworkVertex artworkGrid(uint id [[vertex_id]], device const float2 *mesh [[buffer(0)]],
                                 constant ArtworkParams &u [[buffer(1)]]) {
    float2 uv=mesh[3*id];
    float2 pos=mix(uv,mix(mesh[3*id+1],mesh[3*id+2],u.movement.x),u.movement.y);
    float2 extent=u.size.xy;
    float pad=max(extent.x,extent.y)*(.03+.06*max(u.movement.y-1.f,0.f));
    float2 ndc=(pos*2-1)*(1+2*pad/extent);
    // Guard only the outer ring. Some narrow control sets bend a boundary
    // into the viewport even with the normal three percent overscan.
    uint side = uint(u.style.w);
    uint column = id%side, row = id/side;
    if(column==0) ndc.x=min(ndc.x,-1.f);
    if(column==side-1) ndc.x=max(ndc.x,1.f);
    if(row==0) ndc.y=max(ndc.y,1.f);
    if(row==side-1) ndc.y=min(ndc.y,-1.f);
    return {float4(ndc.x,-ndc.y,0,1),uv};
}

// Distances are in short-edge units, after the existing mesh displacement.
// The two nearest regions share a moving soft edge. At a three-way junction
// normalize all participating weights to keep the luminance continuous.
static float3 refinedArtwork(float2 p, float t, float3 detail, constant ArtworkParams &u) {
    float low = u.bands.x, mid = u.bands.y;
    float a = t / 70.f, b = t / 90.f, c = t / 120.f;
    float2 point = p * (0.5f * max(u.size.x,u.size.y) / min(u.size.x,u.size.y));
    float2 orbit = float2(cos(-a/2),sin(-a/2));
    float2 motion = float2(cos(b),sin(b));
    float2 drift = float2(cos(c),sin(c));
    float2 bend = sin(5.f*point.yx + float2(a,-b));
    point += bend * (.034f * u.movement.y + .018f * mid);
    float4 d = float4(length(point - .32f*motion - .09f*orbit),
                      length(point + .36f*drift - .04f*mid*motion),
                      length(point - .42f*orbit + .12f*motion),
                      length(point + .37f*motion.yx + .15f*drift));
    d.x -= low * .05f;
    d.z += low * .035f;
    float closest = min(min(d.x,d.y),min(d.z,d.w));
    float width = mix(.08f,.22f,u.movement.x) * (1.f - .30f*low);
    float4 weights = 1.f - smoothstep(float4(0.f),float4(width),d-closest);
    weights /= dot(weights,float4(1.f));

    float3 mainColor = u.primary.rgb;
    float3 second = mix(u.secondary.rgb,mainColor,.42f) * .94f;
    float3 highlight = mix(u.accent.rgb,mainColor,.25f) * .70f;
    float3 dark = mix(u.shadow.rgb,u.accent.rgb,.11f);
    float3 field = mainColor*weights.x + second*weights.y + highlight*weights.z + dark*weights.w;
    float3 color = mix(detail,field,.75f);
    // Preserve dark areas and roll off bright lettering before applying the
    // user's controls. All adjustments stay neutral on a grey cover.
    float y = dot(color,float3(.2126f,.7152f,.0722f));
    float exposure = (.645f - .26f*u.style.x) / (1.f + y*.52f);
    color = mix(float3(y),color,u.style.z*.53f) * exposure;
    color = (color - .16f)*u.style.y + .16f;
    return .026f + max(color,0.f);
}

// Original 53 UV mapping and 55 cover composite, fused into the grid pass.
fragment float4 artworkLayers(ArtworkVertex in [[stage_in]],constant ArtworkParams &u [[buffer(1)]],
                               texture2d<float> old [[texture(0)]], texture2d<float> art [[texture(1)]]) {
    constexpr sampler s(address::mirrored_repeat,filter::linear);
    float2 p=(2*in.uv-1)*u.size.xy/max(u.size.x,u.size.y)/u.movement.z;
    float t=u.size.z*6.2831853f, a=t/70;
    constexpr sampler soft(address::mirrored_repeat,filter::linear,mip_filter::nearest);
    float3 result=0, detail=0;
    for(int i=0;i<3;i++){
        int layer=i==0?0:3-i;
        float2 center=layer==0?float2(0):layer==2?float2(-.25,.15):float2(.1+cos(-a/2),sin(-a/2));
        float angle=layer==0?t/120:layer==2?t/90+M_PI_F:a;
        float2 r=p-center;
        float2 q=(cos(angle)*r+sin(angle)*float2(-r.y,r.x))/(layer==0?2.8f:1.4f);
        float edge = .5f - max(abs(q.x),abs(q.y));
        if(edge < 0.f) continue;
        if(u.movement.w > 0.f) {
            float3 sampleColor = mix(old.sample(soft,q-.5f,level(3.f)).rgb,
                                     art.sample(soft,q-.5f,level(3.f)).rgb,u.size.w);
            detail = mix(detail,sampleColor,layer == 0 ? 1.f : smoothstep(0.f,.09f,edge));
            if(u.movement.w >= 1.f) continue;
        }
        float3 rgb=mix(old.sample(s,q-.5f).rgb,art.sample(s,q-.5f).rgb,u.size.w);
        rgb=(min(rgb,1.f)*(1-u.style.x-layer*.0076f)-.5f)*u.style.y+.5f;
        result=mix(float3(dot(rgb,float3(.2126,.7152,.0722))),rgb,u.style.z);
    }
    float3 base = mix(result,float3(1),.095f);
    if(u.movement.w <= 0.f) return float4(base,1);
    return float4(mix(base,refinedArtwork(p,t,detail,u),u.movement.w),1);
}

vertex ArtworkVertex artworkQuad(uint i [[vertex_id]]) {
    float2 uv=float2(i==1?2:0,i==2?2:0);
    return {float4(uv*float2(2,-2)+float2(-1,1),0,1),uv};
}

// 18 / 19: paired linear samples, analytic extent normalization.
// 20: three-tap reconstruction at the subpixel phase of the larger surface.
fragment float4 artworkFilter(ArtworkVertex in [[stage_in]], texture2d<float> src [[texture(0)]],
                               constant float2 *k [[buffer(0)]]) {
    constexpr sampler s(coord::pixel,address::clamp_to_zero,filter::linear);
    float2 axis=k[0], p=in.p.xy;
    float f=k[1].x;
    float4 color=0;
    if (f<0) {
        f=-f;
        float inv=1/f, along=dot(p,axis)-.5f, i=floor(along*inv);
        float phase=2*(along-f*i)*inv, x=phase-1+inv, xx=x*x, xxx=x*xx;
        float alpha=k[1].y;
        float3 w=float3((4-5*x-2*xx+3*xxx)/8+.5f*alpha*(phase-2+inv+xx-xxx),
                        (.5f-alpha)*xx+alpha,
                        (4+5*x-2*xx-3*xxx)/8+.5f*alpha*(-inv-phase+xx+xxx));
        float2 q=p+axis*(i-along);
        color=src.sample(s,q-axis)*w.x+src.sample(s,q)*w.y+src.sample(s,q+axis)*w.z;
    } else {
        float2 q=p+axis*(dot(p,axis)*(f-1));
        color=src.sample(s,q)*k[1].y;
        for(int i=0;i<int(k[2].x);i++){
            float2 d=axis*k[i+3].x;
            color+=(src.sample(s,q+d)+src.sample(s,q-d))*k[i+3].y;
        }
    }
    return float4(color.rgb/max(color.a,.000001f),1);
}

fragment float4 artworkPresent(ArtworkVertex in [[stage_in]], texture2d<float> a [[texture(0)]],
                               texture2d<float> b [[texture(1)]], constant float2 &output [[buffer(0)]]) {
    constexpr sampler s(address::clamp_to_edge,filter::linear);
    float3 rgb = mix(a.sample(s,in.uv).rgb,b.sample(s,in.uv).rgb,output.x);
    float n1 = fract(52.9829189f * fract(dot(in.p.xy, float2(0.06711056f, 0.00583715f))));
    float n2 = fract(52.9829189f * fract(dot(in.p.xy + float2(17.0f, 31.0f), float2(0.06711056f, 0.00583715f))));
    float dither = (n1 + n2 - 1.0f) / 255.0f;
    return float4(saturate(rgb * output.y + float3(dither)), 1);
}
