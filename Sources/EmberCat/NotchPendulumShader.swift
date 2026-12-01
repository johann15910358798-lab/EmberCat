/// Graphite hardware with inset ice-blue light strips and restrained optical bloom.
enum NotchPendulumShader {
    static let source = #"""
    struct PendulumUniforms {
        float4 joints;
        float4 anchor; // pivot x/y, trail count, reserved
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
        float mask = 1.0-smoothstep(width-aa,width+aa,distance);
        // A substantial opaque chassis carries a bevel and recessed luminous rails.
        float bevel = pow(clamp(abs(across)/width,0.0,1.0),4.0);
        float reflection = pow(max(0.0,1.0-abs(across/width+.25)),5.0);
        float3 metal = float3(.012,.022,.030) + bevel*float3(.025,.044,.054)
            + reflection*float3(.045,.067,.080);
        under = over(metal,mask,under);
        float ends = smoothstep(1.7,3.2,along)*(1.0-smoothstep(lengthAB-3.2,lengthAB-1.7,along));
        float rail = abs(abs(across)-width*.73);
        float glow = exp(-rail*rail/2.6)*ends*(.035+.035*heat);
        under = over(light,glow,under);
        float strip = (1.0-smoothstep(.15,.46+aa*.35,rail))*ends;
        // Both edges are lit, but the nearer edge catches a colder highlight.
        float facing = smoothstep(-.3,.3,across);
        float3 tint = mix(light*.68,mix(light,float3(.88,.98,1.0),.46),facing);
        return over(tint,strip,under);
    }

    float4 pendulumHub(float2 p, float2 center, float radius, float3 light,
                       float heading, float heat, float aa, float4 under) {
        float2 q = p-center;
        float d = length(q);
        float ring = abs(d-(radius-.75));
        float angle = atan2(q.y,q.x)-heading;
        // Two narrow breaks expose the dark housing instead of a featureless orb.
        float gap = 1.0-smoothstep(.94,.99,abs(cos(angle)));
        under = over(light,exp(-ring*ring/4.0)*(.045+.035*heat),under);
        float body = 1.0-smoothstep(radius-aa,radius+aa,d);
        float sheen = pow(max(0.0,dot(normalize(float3(q/radius,.7)),normalize(float3(-.5,-.7,1.0)))),9.0);
        under = over(float3(.008,.015,.021)+sheen*float3(.065,.09,.10),body,under);
        float band = (1.0-smoothstep(.36,.66+aa*.3,ring))*gap;
        under = over(mix(light,float3(.84,.96,1),.48),band,under);
        // An offset crescent reflection gives the black centre a polished surface.
        float crescent = (1.0-smoothstep(.12,.36,abs(length(q-float2(.5,.6))-(radius-2.1))))
            *smoothstep(.0,.7,-q.y/radius)*.22;
        return over(float3(.30,.48,.55),crescent,under);
    }

    fragment float4 pendulumFragment(Vertex in [[stage_in]], constant Uniforms &u [[buffer(0)]],
        constant PendulumUniforms &v [[buffer(1)]], constant float4 *trail [[buffer(2)]]) {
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
        float3 first = mix(v.firstColor.rgb*.78,v.firstColor.rgb,h);
        float3 second = mix(v.secondColor.rgb*.78,v.secondColor.rgb,h);
        float4 result = float4(0.0);
        float2 trails = float2(0.0), halos = float2(0.0);
        int count = int(v.anchor.z);
        for (int i=1; i<count; ++i) {
            float age = float(i)/float(max(1,count-1));
            float weight = age*age*age;
            float4 a = trail[i-1], b = trail[i];
            if (all(q >= min(a.zw,b.zw)-5.0) && all(q <= max(a.zw,b.zw)+5.0)) {
                float d = pendulumSegment(q,a.zw,b.zw);
                trails.y = max(trails.y,(1.0-smoothstep(.18,.75+h*.25,d))*weight);
                halos.y = max(halos.y,exp(-d*d/4.0)*weight);
            }
            if (all(q >= min(a.xy,b.xy)-3.0) && all(q <= max(a.xy,b.xy)+3.0)) {
                float d = pendulumSegment(q,a.xy,b.xy);
                trails.x = max(trails.x,(1.0-smoothstep(.08,.48,d))*weight);
                halos.x = max(halos.x,exp(-d*d/2.5)*weight);
            }
        }
        result = over(first,halos.x*(.018+.025*h),result);
        result = over(second,halos.y*(.035+.065*h),result);
        result = over(float3(.015,.055,.068),trails.x*.28,result);
        result = over(first,trails.x*(.08+.15*h),result);
        result = over(float3(.012,.045,.06),trails.y*.4,result);
        result = over(second,trails.y*(.22+.48*h),result);

        // Fixed tether stays subtle, leaving the two rigid moving links dominant.
        float stem = pendulumSegment(p,float2(pivot.x,u.notchSize.y+1.0),pivot);
        result = over(float3(.06,.12,.15),(1.0-smoothstep(.25,.85,stem))*.75,result);
        result = over(first,(1.0-smoothstep(.10,.38,stem))*.24,result);
        result = pendulumRod(q,float2(0),v.joints.xy,2.15,first,h,aa,result);
        result = pendulumRod(q,v.joints.xy,v.joints.zw,1.85,second,h,aa,result);
        float firstAngle = atan2(v.joints.y,v.joints.x);
        float secondAngle = atan2(v.joints.w-v.joints.y,v.joints.z-v.joints.x);
        result = pendulumHub(q,float2(0),3.15,first,0.0,h,aa,result);
        result = pendulumHub(q,v.joints.xy,4.05,first,firstAngle,h,aa,result);
        result = pendulumHub(q,v.joints.zw,4.8,second,secondAngle,h,aa,result);
        // A dark mounting saddle with one inset light strip meets the notch.
        float plate = pendulumSegment(p,float2(pivot.x-7,u.notchSize.y+1.0),
            float2(pivot.x+7,u.notchSize.y+1.0));
        result = over(float3(.018,.030,.04),1.0-smoothstep(.6,1.3,plate),result);
        result = over(first,(1.0-smoothstep(.1,.45,plate))*.7,result);
        float margin = smoothstep(0.0,4.0,min(p.x,u.viewport.x-p.x))
            *smoothstep(0.0,5.0,u.viewport.y-p.y);
        result *= outside*margin;
        return (result+anchor*(1.0-result.a))*u.visibility;
    }
    """#
}
