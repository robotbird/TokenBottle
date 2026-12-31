//
//  Liquid.metal — TokenBottle
//
//  运行时编译（MTLDevice.makeLibrary(source:)），不依赖 Xcode 的 Metal 工具链。
//  一个全屏三角形 + 片元着色器，程序化绘制：容器 SDF（试管 / 酒瓶）、液面、气泡、玻璃。
//  坐标系：u 以容器底部的中心为原点，容器高度 = 1，y 向上。
//  输出预乘 alpha（premultiplied），窗口为透明 NSPanel。
//
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4 liquidColor;     // rgb + a(液体不透明度)
    float4 airColor;        // 空管区域的玻璃底色
    float2 resolution;      // 窗口尺寸（pt）
    float2 pad0;
    float time;
    float level;            // 0..1
    float tilt;             // 液面斜率（unit y / unit x）
    float waveAmp;          // 0..~1.2
    float bubbleIntensity;  // 0..1
    float vortex;           // 0..1 排放涡流
    float glow;             // 0..1 预警泛红
    float scale;            // 像素 / pt
    int   shape;            // 0 = 试管, 1 = 酒瓶
    int   flags;            // bit0 玻璃, bit1 刻度, bit2 阴影, bit3 液体
    float pad1;
    float pad2;
    float4 logoRect;        // 漂浮 logo：中心 (cx, cy)、半边长、旋转角（单位同容器）
    float4 logoParams;      // 不透明度、预留、预留、是否显示
};

constant int FLAG_GLASS  = 1 << 0;
constant int FLAG_TICKS  = 1 << 1;
constant int FLAG_SHADOW = 1 << 2;
constant int FLAG_LIQUID = 1 << 3;

// 容器几何（单位：高度 = 1）
constant float TUBE_R    = 0.125;   // 试管半径
constant float BOTTLE_B  = 0.165;   // 瓶身半宽
constant float BOTTLE_N  = 0.050;   // 瓶颈半宽

struct VOut { float4 position [[position]]; };

vertex VOut vertex_main(uint vid [[vertex_id]]) {
    float2 pos = float2(float((vid << 1) & 2), float(vid & 2));   // (0,0) (2,0) (0,2)
    VOut o;
    o.position = float4(pos * 2.0 - 1.0, 0.0, 1.0);
    return o;
}

// ---------- 工具 ----------
float hash11(float p) { p = fract(p * 0.1031); p *= p + 33.33; p *= p + p; return fract(p); }
float hash21(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}
float smax(float a, float b, float k) {           // 平滑 max（圆角用）
    float h = clamp(0.5 + 0.5 * (a - b) / k, 0.0, 1.0);
    return mix(b, a, h) + k * h * (1.0 - h);
}
void blendOver(thread float3 &col, thread float &a, float3 c, float ca) {   // c 已预乘
    col = c + (1.0 - ca) * col;
    a   = ca + (1.0 - ca) * a;
}

// ---------- 容器剖面：半宽 w(y) ----------
float tubeWidth(float y) {
    float w = (y < TUBE_R) ? sqrt(max(0.0, TUBE_R * TUBE_R - (y - TUBE_R) * (y - TUBE_R))) : TUBE_R;
    w += 0.02  * smoothstep(0.952, 0.975, y);                                    // 外翻管口
    w -= 0.004 * smoothstep(0.935, 0.945, y) * (1.0 - smoothstep(0.945, 0.952, y)); // 口下细颈
    return w;
}
float bottleWidth(float y) {
    float s = smoothstep(0.56, 0.74, y);
    s = s * s * (3.0 - 2.0 * s);
    float w = mix(BOTTLE_B, BOTTLE_N, s);                                         // 瓶肩
    w -= 0.006 * smoothstep(0.938, 0.948, y) * (1.0 - smoothstep(0.948, 0.958, y)); // 瓶颈环
    w += 0.014 * smoothstep(0.962, 0.972, y);                                     // 瓶口法兰
    return w;
}
float width(float y, int shape) { return shape == 0 ? tubeWidth(y) : bottleWidth(y); }

float wallT(int shape)   { return shape == 0 ? 0.016 : 0.011; }
float bottomY(int shape) { return wallT(shape); }
float topY(int shape)    { return shape == 0 ? 0.95 : 0.935; }   // 满瓶：与试管同高，到瓶颈环下方

// ---------- 容器 SDF（外表面） ----------
float containerSDF(float2 u, int shape) {
    float x = abs(u.x), y = u.y;
    float d;
    if (shape == 0) {
        if (y < TUBE_R) {
            d = length(float2(u.x, y - TUBE_R)) - TUBE_R;                // 圆底
        } else {
            float w  = tubeWidth(y);
            float dw = (tubeWidth(y + 0.0015) - tubeWidth(y - 0.0015)) / 0.003;
            d = (x - w) / sqrt(1.0 + dw * dw);                            // 直壁 + 管口
        }
    } else {
        float w  = bottleWidth(y);
        float dw = (bottleWidth(y + 0.0015) - bottleWidth(y - 0.0015)) / 0.003;
        d = (x - w) / sqrt(1.0 + dw * dw);
        d = smax(d, -y, 0.03);                                            // 底部圆角
    }
    return max(d, y - 1.0);                                               // 顶部开口
}

// ---------- 液面 ----------
float surfaceY(float2 u, constant Uniforms& U, float wIn) {
    float xr = u.x / max(wIn, 1e-4);
    float wave = 0.6 * sin(xr * 3.5 + U.time * 2.1)
               + 0.3 * sin(xr * 6.3 - U.time * 3.3)
               + 0.1 * sin(xr * 11.0 + U.time * 4.7);
    float surf = mix(bottomY(U.shape) + 0.012, topY(U.shape), U.level)
               + U.tilt * u.x
               + U.waveAmp * 0.011 * wave;
    surf -= U.vortex * 0.035 * exp(-xr * xr * 2.5) * (0.6 + 0.4 * sin(U.time * 13.0));  // 涡流凹陷
    return surf;
}

// ---------- 气泡 ----------
float bubbles(float2 u, float surf, float density, float time, int shape) {
    if (density <= 0.01) return 0.0;
    float acc = 0.0;
    const float cell = 0.03;
    float2 gi = floor(u / cell);
    float yb = bottomY(shape);
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 cid = gi + float2(i, j);
            float h = hash21(cid);
            if (h > 0.08 + density * 0.85) continue;
            float r     = mix(0.0025, 0.0085, hash11(h * 91.7));
            float speed = mix(0.10, 0.22, hash11(h * 17.3)) * (r / 0.0085 * 0.6 + 0.5);
            float span  = max(0.02, surf - yb - 2.0 * r);
            float yy    = yb + r + fmod(h * 53.0 + time * speed, span);
            float xx    = (cid.x + 0.15 + 0.7 * hash11(h * 43.1)) * cell
                        + 0.004 * sin(time * 2.5 + h * 6.2831);
            float wIn = width(yy, shape) - wallT(shape);
            if (abs(xx) > wIn - r - 0.004) continue;
            float dd = length(u - float2(xx, yy));
            if (dd < r) {
                float ring = smoothstep(r, r * 0.72, dd) * smoothstep(r * 0.3, r * 0.55, dd);
                float hl   = exp(-pow(length(u - float2(xx - r * 0.35, yy + r * 0.35)) / (r * 0.4), 2.0));
                acc += 0.35 * ring + 0.5 * hl;
            }
        }
    }
    return acc;
}

// ---------- 主片元 ----------
fragment float4 fragment_main(VOut in [[stage_in]], constant Uniforms& U [[buffer(0)]],
                              texture2d<float> logoTex [[texture(0)]], sampler logoSmp [[sampler(0)]]) {
    // 像素 → pt（y 向上）
    float2 pts = float2(in.position.x, U.resolution.y * U.scale - in.position.y) / U.scale;
    float  H   = U.resolution.y * 0.78;                 // 容器高度（pt），下方留给 HUD
    float2 org = float2(U.resolution.x * 0.5, U.resolution.y * 0.17);
    float2 u   = (pts - org) / H;
    float  px  = 1.0 / H;                               // 1pt 对应的单位长度
    int    shape = U.shape;
    float  t   = wallT(shape);

    float d  = containerSDF(u, shape);                  // 外表面
    float di = d + t;                                   // 内表面（近似偏移）
    bool inside = d < 0.0;
    float wHere = width(clamp(u.y, 0.0, 1.0), shape);

    float3 col = 0.0;
    float alpha = 0.0;

    // 0) 桌面投影
    if ((U.flags & FLAG_SHADOW) != 0 && u.y < 0.0) {
        float sh = exp(-pow(u.x / (wHere * 1.15 + 0.01), 2.0) * 2.0) * exp(u.y / 0.018);
        blendOver(col, alpha, float3(0.0), 0.32 * sh);
    }

    // 1) 玻璃内壁底色（空气区）
    if (inside) {
        float a0 = 0.05 + 0.06 * smoothstep(0.2, 1.0, u.y);
        blendOver(col, alpha, U.airColor.rgb * a0, a0);
    }

    // 2) 液体
    bool hasLiquid = U.level > 0.0 && (U.flags & FLAG_LIQUID) != 0;
    if (hasLiquid && di < 0.0) {
        float wIn  = max(wHere - t, 0.005);
        float surf = surfaceY(u, U, wIn);
        float xr   = u.x / wIn;
        float eh   = 0.012;                                                   // 顶面椭圆半高
        float topFace = (u.y >= surf) ? 1.0 - step(1.0, xr * xr + pow((u.y - surf) / eh, 2.0)) : 0.0;
        if (u.y < surf || topFace > 0.5) {
            float yb = bottomY(shape);
            float depth = clamp((surf - u.y) / 0.35, 0.0, 1.0);
            float3 C  = U.liquidColor.rgb;
            float3 lc = mix(C * 1.18, C * 0.5, depth);
            lc *= 1.0 - 0.4 * pow(abs(xr), 4.0);                             // 圆柱边缘变暗
            lc += 0.16 * exp(-pow((xr + 0.45) / 0.14, 2.0));                  // 左侧高光带
            lc += 0.05 * exp(-pow((xr - 0.85) / 0.1, 2.0));                   // 右侧轮廓光
            float ds = surf - u.y;
            lc += 0.25 * exp(-pow(ds / 0.004, 2.0)) * (0.35 + 0.65 * xr * xr); // 弯月面
            lc += bubbles(u, surf, U.bubbleIntensity, U.time, shape);
            if (shape == 1) lc *= 1.0 - 0.22 * exp(-pow(u.x / 0.09, 2.0) * 2.0) * exp(-(u.y - yb) * 30.0); // 瓶底凹槽（punt）
            lc  = mix(lc, float3(0.95, 0.18, 0.12), U.glow * exp(-(u.y - yb) * 22.0) * 0.7); // 预警泛红
            if (topFace > 0.5) lc = C * 1.3 + 0.08;                           // 顶面更亮
            float lineMask = 1.0 - smoothstep(0.6 * px, 1.4 * px, abs(ds));
            lc = mix(lc, float3(1.0), 0.55 * lineMask * (1.0 - 0.5 * xr * xr)); // 液面高光线
            float la = U.liquidColor.a;
            blendOver(col, alpha, lc * la, la);
        }
    }

    // 2b) 漂浮的 logo：只画在玻璃内腔；水下折射 + 随深度染色变暗 + 焦散微光，露出液面部分清晰
    if (U.logoParams.w > 0.5 && U.logoParams.x > 0.005 && di < 0.0) {
        float2 c = U.logoRect.xy;
        float hs = U.logoRect.z;
        float ang = U.logoRect.w;
        float2 l = u - c;
        // 空瓶里的卡片向后仰，底边保持接地，上缘略微收窄。
        if (U.level <= 0.0) {
            float foot = -0.90 * hs;
            l.y = foot + (l.y - foot) / 0.86;
            l.x /= 1.0 - 0.09 * saturate((l.y - foot) / (1.8 * hs));
        }
        float cs = cos(-ang), sn = sin(-ang);
        float2 r = float2(l.x * cs - l.y * sn, l.x * sn + l.y * cs);
        float2 uv = r / (2.0 * hs) + 0.5;
        float wIn2 = max(wHere - t, 0.005);
        float surf = hasLiquid ? surfaceY(u, U, wIn2) : -1.0; // 空瓶不折射、染色或产生液面亮边
        // 投在液体 / 后壁上的软阴影
        float sh = exp(-(pow(l.x / (hs * 1.1), 2.0) * 3.0 + pow((l.y + hs * 1.25) / (hs * 0.35), 2.0) * 2.0));
        if (l.y < -hs * 0.6) blendOver(col, alpha, float3(0.0), 0.22 * sh * U.logoParams.x);
        if (uv.x > 0.0 && uv.x < 1.0 && uv.y > 0.0 && uv.y < 1.0) {
            float below = step(u.y, surf);                       // 1 = 水下
            float2 ruv = uv;                                      // 水下折射：缓慢扭动
            ruv.x += below * 0.007 * sin(u.y * 70.0 + U.time * 2.3) * (0.6 + 0.4 * U.waveAmp);
            ruv.y += below * 0.005 * sin(u.x * 55.0 - U.time * 1.7);
            float4 s = logoTex.sample(logoSmp, ruv);
            float depth = max(0.0, surf - u.y);
            float att = exp(-depth * 2.0);                        // 越深越暗、越接近液体色
            float3 tint = mix(U.liquidColor.rgb * 1.6, float3(1.0), att);
            float3 lc = s.rgb * mix(0.55, 1.0, att) * tint;
            float ca = pow(abs(sin(u.x * 45.0 + U.time * 1.3) * sin(u.y * 38.0 - U.time * 1.1)), 6.0);
            lc += below * 0.10 * ca;                              // 焦散微光
            lc += 0.25 * exp(-pow((u.y - surf) / 0.006, 2.0));    // 与液面交界处的亮边
            float a = s.a * U.logoParams.x;
            if (a > 0.001) blendOver(col, alpha, lc * a, a);
        }
    }

    // 3) 玻璃：软阴影、管壁底色、反射光带、双层轮廓、管口
    if ((U.flags & FLAG_GLASS) != 0) {
        float xrG  = u.x / max(wHere, 1e-4);
        float band = (inside && di > 0.0) ? 1.0 : 0.0;
        float vg   = 0.45 + 0.55 * smoothstep(0.1, 1.0, u.y);

        // 3a) 向下偏移的软阴影：浅色背景上也能看到玻璃轮廓
        if (!inside && (U.flags & FLAG_SHADOW) != 0) {
            float ds2  = containerSDF(u + float2(0.0, 0.012), shape);
            float halo = exp(-max(0.0, ds2) / 0.014) * (0.55 + 0.45 * smoothstep(1.0, 0.0, u.y));
            blendOver(col, alpha, float3(0.0), 0.22 * halo);
        }
        // 3b) 反射光带（叠在所有内容之上）
        if (inside) {
            float refl = (0.45 * exp(-pow((xrG + 0.58) / 0.075, 2.0))
                        + 0.14 * exp(-pow((xrG - 0.74) / 0.11, 2.0))) * vg;
            blendOver(col, alpha, float3(1.0) * refl, refl);
        }
        // 3c) 管壁：淡蓝灰玻璃底色，左侧更亮
        if (band > 0.5) {
            float ba = 0.12 + 0.12 * smoothstep(0.0, 1.0, -xrG);
            blendOver(col, alpha, float3(0.80, 0.88, 0.96) * ba, ba);
            float inner = 1.0 - smoothstep(0.0, 1.2 * px, abs(di));
            blendOver(col, alpha, float3(0.08, 0.12, 0.16) * (0.26 * inner), 0.26 * inner);
        }
        // 3d) 双层轮廓：外缘深色细线 + 内侧亮线（亮线左侧 / 顶部更强）
        float edgeDark  = 1.0 - smoothstep(0.0, 1.1 * px, abs(d - 0.25 * px));
        float edgeLight = 1.0 - smoothstep(0.0, 1.1 * px, abs(d + 1.5 * px));
        float lightSide = 0.35 + 0.45 * smoothstep(0.0, 0.9, -xrG) + 0.20 * smoothstep(0.3, 1.0, u.y);
        blendOver(col, alpha, float3(0.05, 0.08, 0.12) * (0.38 * edgeDark), 0.38 * edgeDark);
        blendOver(col, alpha, float3(1.0) * (0.6 * edgeLight * lightSide), 0.6 * edgeLight * lightSide);
        // 3e) 管口
        float rim = 1.0 - smoothstep(0.0, 3.0 * px, abs(u.y - 1.0));
        if (rim > 0.0 && abs(u.x) < wHere + 0.004) {
            blendOver(col, alpha, float3(1.0) * (0.6 * rim), 0.6 * rim);
        }
    }

    // 4) 酒瓶软木塞
    if (shape == 1) {
        float cw = bottleWidth(0.99) - 0.004;
        if (u.y > 0.955 && u.y < 1.0 && abs(u.x) < cw) {
            float3 cc = float3(0.72, 0.52, 0.32) * (0.85 + 0.15 * smoothstep(-cw, cw, u.x));
            cc -= 0.25 * smoothstep(0.985, 1.0, u.y);
            blendOver(col, alpha, cc * 0.95, 0.95);
        }
    }

    // 5) 试管刻度 25/50/75/100%
    if (shape == 0 && (U.flags & FLAG_TICKS) != 0) {
        for (int k = 1; k <= 4; k++) {
            float yk  = mix(bottomY(0) + 0.012, topY(0), float(k) / 4.0);
            float len = (k == 2) ? 0.045 : 0.03;
            float x0  = tubeWidth(yk) + 0.012;
            float m   = (1.0 - smoothstep(0.5 * px, 1.2 * px, abs(u.y - yk))) * step(x0, u.x) * step(u.x, x0 + len);
            if (m > 0.0) blendOver(col, alpha, float3(1.0) * (0.45 * m), 0.45 * m);
        }
    }

    return float4(col, alpha);
}
