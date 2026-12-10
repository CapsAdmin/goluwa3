local glsl_common = import("goluwa/render3d/core/glsl_common.lua")
return glsl_common.GetConstantsGLSL() .. [[

    static const int Iterations=14;
    static const float detail=.00002;
    static const float Scale=1.976;

    static float3 lightdir=normalize(float3(0.,-0.3,-1.));

    static float ot=0.;
    static float det=0.;

    static float hitfloor;

    float smin( float a, float b, float k )
    {
        float h = clamp( 0.5+0.5*(b-a)/k, 0.0, 1.0 );
        return lerp( b, a, h ) - k*h*(1.0-h);
    }

    float de(float3 pos) {
        hitfloor=0.;
        float3 p=pos;
        p.xz=abs(.5-floored_mod(pos.xz,1.))+.01;
        float DEfactor=1.;
        ot=1000.;
        for (int i=0; i<Iterations; i++) {
            p = abs(p)-float3(0.,2.,0.);  
            float r2 = dot(p, p);
            float sc=Scale/clamp(r2,0.4,1.);
            p*=sc; 
            DEfactor*=sc;
            p = p - float3(0.5,1.,0.5);
        }
        float fl=pos.y-3.013;
        float d=min(fl,length(p)/DEfactor-.0005);
        d=min(d,-pos.y+3.9);
        if (abs(d-fl)<.0001) hitfloor=1.;
        return d;
    }

    float3 normal(float3 p) {
        float3 e = float3(0.0,det,0.0);
        return normalize(float3(
                de(p+e.yxx)-de(p-e.yxx),
                de(p+e.xyx)-de(p-e.xyx),
                de(p+e.xxy)-de(p-e.xxy)
                )
            );	
    }

    float shadow(float3 pos, float3 sdir) {
        float totalDist =2.0*det, sh=1.;
        for (int steps=0; steps<30; steps++) {
            if (totalDist<1.) {
                float3 p = pos - totalDist * sdir;
                float dist = de(p)*1.5;
                if (dist < detail)  sh=0.;
                totalDist += max(0.05,dist);
            }
        }
        return max(0.,sh);	
    }

    float calcAO( const float3 pos, const float3 nor ) {
        float aodet=detail*80.;
        float totao = 0.0;
        float sca = 10.0;
        for( int aoi=0; aoi<5; aoi++ ) {
            float hr = aodet + aodet*float(aoi*aoi);
            float3 aopos =  nor * hr + pos;
            float dd = de( aopos );
            totao += -(dd-hr)*sca;
            sca *= 0.75;
        }
        return clamp( 1.0 - 5.0*totao, 0.0, 1.0 );
    }

    float kset(float3 p) {
        p=abs(.5-frac(p*20.));
        float es, l=es=0.;
        for (int i=0;i<13;i++) {
            float pl=l;
            l=length(p);
            p=abs(p)/dot(p,p)-.5;
            es+=exp(-1./abs(l-pl));
        }
        return es;	
    }

    float3 light(in float3 p, in float3 dir) {
        float hf=hitfloor;
        float3 n=normal(p);
        float sh=clamp(shadow(p, lightdir)+hf,.4,1.);
        float ao=calcAO(p,n);
        float diff=max(0.,dot(lightdir,-n))*sh*1.3;
        float amb=max(0.2,dot(dir,-n))*.4;
        float3 r = reflect(lightdir,n);
        float spec=pow(max(0.,dot(dir,-r))*sh,10.)*(.5+ao*.5);
        float k=kset(p)*.18; 
        float3 col=lerp(float3(k*1.1,k*k*1.3,k*k*k),float3(k),.45)*2.;
        col=col*ao*(amb*float3(.9,.85,1.)+diff*float3(1.,.9,.9))+spec*float3(1,.9,.5)*.7;	
        return col;
    }

    float3 raymarch(in float3 from, in float3 dir) 
    {
        float t=0.0;
        float cc=cos(t*.03); float ss=sin(t*.03);
        float2x2 rot=float2x2(cc,ss,-ss,cc);
        float glow,d=1., totdist=glow=0.;
        float3 p, col=float3(0.);
        float steps;
        for (int i=0; i<130; i++) {
            if (d>det && totdist<3.5) {
                p=from+totdist*dir;
                d=de(p);
                det=detail*(1.+totdist*55.);
                totdist+=d; 
                glow+=max(0.,.0075-d)*exp(-totdist);
                steps++;
            }
        }
        float l=pow(max(0.,dot(normalize(-dir),normalize(lightdir))),10.);
        float3 backg=float3(.8,.85,1.)*.25*(2.-l)+float3(1.,.9,.65)*l*.4;
        float hf=hitfloor;
        if (d<det) {
            col=light(p-det*dir*1.5, dir); 
            if (hf>0.5) col*=float3(1.,.85,.8)*.6;
            col*=min(1.2,.5+totdist*totdist*1.5);
            col = lerp(col, backg, 1.0-exp(-1.3*pow(totdist,1.3)));
        } else { 
            col=backg;
        }
        col+=glow*float3(1.,.9,.8)*.34;
        col+=float3(1,.8,.6)*pow(l,8.)*3;
        col = col*float3(1.55, 1, 1)*1.8;
        return col; 
    }


    float3 get_atmosphere(float3 dir, float3 sunDir, float3 camPos) {
        float3 yoffset = float3(0., -0.22, 0.);
        float3 from = float3(0.0, 3.04 + yoffset.y * 0.1, -2.0);
        return raymarch(from, normalize(dir));
    }
]]
