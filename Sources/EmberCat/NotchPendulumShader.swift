/// Graphite hardware with inset ice-blue light strips and restrained optical bloom.
enum NotchPendulumShader {
    static let source = #"""
    struct PendulumUniforms {
        float4 joints;
        float4 anchor; // pivot x/y, trail count, visual scale
        float4 firstColor;
        float4 secondColor;
    };

    float pendulumSegment(float2 p, float2 a, float2 b) {
        float2 v = b-a;
        return length(p-a-v*clamp(dot(p-a,v)/max(dot(v,v),.0001),0.0,1.0));
    }

    float4 pendulumRod(float2 p, float2 a, float2 b, float width, float3 light,
                       float heat, float aa, float4 under) {
        float2 axis = normalize(b-a);
        float2 normal = float2(-axis.y,axis.x);
        float lengthAB = length(b-a);
        float along = dot(p-a,axis);
        float across = dot(p-a,normal);
        float distance = pendulumSegment(p,a,b);
        if (distance > width+5.0) return under;
        float mask = 1.0-smoothstep(width-aa,width+aa,distance);
        // A substantial opaque chassis carries a bevel and recessed luminous rails.
        float bevel = pow(clamp(abs(across)/width,0.0,1.0),4.0);
        float reflection = pow(max(0.0,1.0-abs(across/width+.25)),5.0);
        float3 metal = float3(.012,.022,.030) + bevel*float3(.025,.044,.054)
            + reflection*float3(.045,.067,.080);
        under = over(metal,mask,under);
        float ends = smoothstep(1.7,3.2,along)*(1.0-smoothstep(lengthAB-3.2,lengthAB-1.7,along));
        float rail = abs(abs(across)-width*.73);
        float glow = exp(-rail*rail/2.6)*ends*(.08+.06*heat);
        under = over(light,glow,under);
        float strip = (1.0-smoothstep(.25,.80+aa*.30,rail))*ends;
        // Both edges are lit, but the nearer edge catches a colder highlight.
        float facing = smoothstep(-.3,.3,across);
        float3 tint = mix(light*.88,mix(light,float3(.88,.98,1.0),.22),facing);
        return over(tint,strip,under);
    }

    float4 pendulumHub(float2 p, float2 center, float radius, float3 light,
                       float heading, float heat, float aa, float4 under) {
        float2 q = p-center;
        float d = length(q);
        if (d > radius+5.0) return under;
        float ring = abs(d-(radius-.75));
        float angle = atan2(q.y,q.x)-heading;
        // Two narrow breaks expose the dark housing instead of a featureless orb.
        float gap = 1.0-smoothstep(.94,.99,abs(cos(angle)));
        under = over(light,exp(-ring*ring/4.0)*(.045+.035*heat),under);
        float body = 1.0-smoothstep(radius-aa,radius+aa,d);
        float sheen = pow(max(0.0,dot(normalize(float3(q/radius,.7)),normalize(float3(-.5,-.7,1.0)))),9.0);
        under = over(float3(.008,.015,.021)+sheen*float3(.065,.09,.10),body,under);
        float band = (1.0-smoothstep(.40,1.0+aa*.3,ring))*gap;
        under = over(mix(light,float3(.84,.96,1),.24),band,under);
        // An offset crescent reflection gives the black centre a polished surface.
        float crescent = (1.0-smoothstep(.12,.36,abs(length(q-float2(.5,.6))-(radius-2.1))))
            *smoothstep(.0,.7,-q.y/radius)*.22;
        return over(float3(.30,.48,.55),crescent,under);
    }

    struct PendulumTrailVertex {
        float4 position [[position]];
        float2 point;
        float4 ends;
        float4 color;
        float3 style; // weight, arm index, visual scale
    };

    // Rasterize only a small rectangle around each trail segment. The old full
    // surface fragment walked every segment for every pixel, including empty space.
    vertex PendulumTrailVertex pendulumTrailVertex(uint vertexID [[vertex_id]], uint instance [[instance_id]],
        constant Uniforms &u [[buffer(0)]], constant PendulumUniforms &v [[buffer(1)]],
        constant float4 *trail [[buffer(2)]]) {
        uint i = instance/2+1, arm = instance%2;
        float2 a = arm == 0 ? trail[i-1].xy : trail[i-1].zw;
        float2 b = arm == 0 ? trail[i].xy : trail[i].zw;
        const float2 corners[] = {float2(0,0),float2(1,0),float2(0,1),
            float2(0,1),float2(1,0),float2(1,1)};
        float2 q = mix(min(a,b)-4.0,max(a,b)+4.0,corners[vertexID]);
        float2 p = q*v.anchor.w+v.anchor.xy;
        float age = float(i)/max(1.0,v.anchor.z-1.0);
        PendulumTrailVertex out;
        out.position = float4(p/u.viewport*float2(2,-2)+float2(-1,1),0,1);
        out.point = p;
        out.ends = float4(a*v.anchor.w+v.anchor.xy,b*v.anchor.w+v.anchor.xy);
        out.color = arm == 0 ? v.firstColor : v.secondColor;
        out.style = float3(age*age*age,float(arm),v.anchor.w);
        return out;
    }

    fragment float4 pendulumTrailFragment(PendulumTrailVertex in [[stage_in]],
        constant Uniforms &u [[buffer(0)]]) {
        float h = clamp(u.heat,0.0,1.0);
        float d = pendulumSegment(in.point,in.ends.xy,in.ends.zw)/in.style.z;
        float width = mix(.65,.95+h*.20,in.style.y);
        float core = 1.0-smoothstep(.08,width,d);
        float halo = exp(-d*d/3.0);
        float alpha = (core*(.18+.40*h)+halo*(.02+.035*h))*in.style.x;
        float aa = .7/u.pixelScale;
        float outside = smoothstep(-aa,aa,rim(in.point,u).y);
        float margin = smoothstep(0.0,4.0,min(in.point.x,u.viewport.x-in.point.x))
            *smoothstep(0.0,5.0,u.viewport.y-in.point.y);
        alpha *= outside*margin*u.visibility;
        return float4(in.color.rgb*alpha,alpha);
    }

    fragment float4 pendulumFragment(Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
        constant PendulumUniforms &v [[buffer(1)]]) {
        if (u.visibility < .0001) return float4(0.0);
        float2 p = in.uv*u.viewport;
        float aa = .7/u.pixelScale;
        float outside = smoothstep(-aa,aa,rim(p,u).y);
        float anchorMask = (1.0-outside)*u.drawsAnchor;
        float4 anchor = float4(float3(.008,.010,.018)*anchorMask,anchorMask);
        if (outside < .001) return anchor*u.visibility;
        float h = clamp(u.heat,0.0,1.0);
        float2 pivot = v.anchor.xy;
        float2 q = p-pivot;
        float3 first = mix(v.firstColor.rgb*.93,v.firstColor.rgb,h);
        float3 second = mix(v.secondColor.rgb*.93,v.secondColor.rgb,h);
        float4 result = float4(0.0);
        // One fixed straight rigid support joins the notch to the bearing.
        // It never follows either angle and stays behind the moving neon arms.
        float support = pendulumSegment(q,float2(0,u.notchSize.y-pivot.y),float2(0));
        float body = 1.0-smoothstep(.35,.65+aa*.3,support);
        float3 supportLight = float3(.44,.76,.84);
        result = over(supportLight,exp(-support*support/2.0)*.14,result);
        result = over(float3(.06,.09,.11),body*.55,result);
        float core = 1.0-smoothstep(.06,.32+aa*.3,support);
        result = over(supportLight,core*.72,result);
        // Keep the mount fixed while the complete moving assembly and trail
        // share the same scale, so no pose needs clipping against the notch.
        q /= v.anchor.w;
        float armAA = aa/v.anchor.w;
        float2 axis1 = v.joints.xy/.8;
        float2 axis2 = (v.joints.zw-v.joints.xy)/1.05;
        float2 tail1 = -.35*axis1, tip1 = 1.15*axis1;
        float2 tail2 = v.joints.xy-.5*axis2, tip2 = v.joints.zw;
        result = pendulumRod(q,tail1,tip1,2.9,first,h,armAA,result);
        result = pendulumHub(q,tail1,3.6,first,0,h,armAA,result);
        result = pendulumHub(q,tip1,4.1,first,0,h,armAA,result);
        result = pendulumRod(q,tail2,tip2,2.6,second,h,armAA,result);
        result = pendulumHub(q,tail2,3.6,second,0,h,armAA,result);
        float firstAngle = atan2(v.joints.y,v.joints.x);
        float secondAngle = atan2(v.joints.w-v.joints.y,v.joints.z-v.joints.x);
        result = pendulumHub(q,float2(0),3.15,first,0.0,h,armAA,result);
        result = pendulumHub(q,v.joints.xy,4.05,mix(first,second,.45),firstAngle,h,armAA,result);
        result = pendulumHub(q,v.joints.zw,4.8,second,secondAngle,h,armAA,result);
        float margin = smoothstep(0.0,4.0,min(p.x,u.viewport.x-p.x))
            *smoothstep(0.0,5.0,u.viewport.y-p.y);
        result *= outside*margin;
        return (result+anchor*(1.0-result.a))*u.visibility;
    }
    """#
}
