#include <metal_stdlib>
using namespace metal;

struct ArtworkVertex { float4 p [[position]]; float2 uv; };
struct ArtworkParams { float4 size; float4 movement; float4 style; };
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

// Original 53 UV mapping and 55 cover composite, fused into the grid pass.
fragment float4 artworkLayers(ArtworkVertex in [[stage_in]],constant ArtworkParams &u [[buffer(1)]],
                               texture2d<float> old [[texture(0)]], texture2d<float> art [[texture(1)]]) {
    constexpr sampler s(address::mirrored_repeat,filter::linear);
    float2 p=(2*in.uv-1)*u.size.xy/max(u.size.x,u.size.y)/u.movement.z;
    float t=u.size.z*6.2831853f, a=t/70;
    float3 result=0;
    for(int i=0;i<3;i++){
        int layer=i==0?0:3-i;
        float2 center=layer==0?float2(0):layer==2?float2(-.25,.15):float2(.1+cos(-a/2),sin(-a/2));
        float angle=layer==0?t/120:layer==2?t/90+M_PI_F:a;
        float2 r=p-center;
        float2 q=(cos(angle)*r+sin(angle)*float2(-r.y,r.x))/(layer==0?2.8f:1.4f);
        if(max(abs(q.x),abs(q.y))>.5f) continue;
        float3 rgb=mix(old.sample(s,q-.5f).rgb,art.sample(s,q-.5f).rgb,u.size.w);
        rgb=(min(rgb,1.f)*(1-u.style.x-layer*.0076f)-.5f)*u.style.y+.5f;
        result=mix(float3(dot(rgb,float3(.2126,.7152,.0722))),rgb,u.style.z);
    }
    return float4(mix(result,float3(1),.095f),1);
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
    return float4(saturate(rgb*output.y),1);
}
