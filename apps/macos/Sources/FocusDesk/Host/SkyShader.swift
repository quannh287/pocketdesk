#if os(macOS)
/// Compiled when the first sky opens: `swift build` on older toolchains does not compile .metal files.
/// Lengths are points from the middle of the scene, y down, x along the sun's course.
enum SkyShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    // Same layout as the Swift structs in SkyRenderer.swift.
    struct Scene { float2 size; float2 course; float2 drift; float scale; float galaxy; float2 mapSize; };
    struct Mark { float2 at; float half_; float soft; float4 color; };
    struct Trail { float4 color; float radius, angle, turn, wave, speed, start, tail, size, sun, step; uint near, lapses; };
    struct Star { float4 color; float along, across, near, beat, slow, fast; };
    struct Rock { float4 color; float orbit, angle, rate, off, half_; };
    struct Drift { float time, span, size, alpha; uint twinkling, part; };
    struct Globe { float2 at; float radius; float angle; float4 light; float4 air; float map; float spin; float rings; float alpha; };
    struct Sun { float radius; float angle; float spin; float time; float energy; float alpha; };

    constant float LEAN = 0.36, UPRIGHT = 0.93295;
    // Sine and cosine of SolarSystem.tilt.
    constant float2 TILT = float2(0.5, 0.8660254);
    // A globe's axis and the direction square to it, leaning out of the screen as the rings do.
    constant float3 POLE = float3(0, -UPRIGHT, LEAN), SQUARE = float3(0, LEAN, UPRIGHT);

    static float4 project(float2 p, constant Scene &s) {
        float2 q = float2(p.x * s.course.x - p.y * s.course.y, p.x * s.course.y + p.y * s.course.x) / (s.size * 0.5);
        return float4(q.x, -q.y, 0, 1);
    }
    static float2 turn(float2 p, float a) { float c = cos(a), s = sin(a); return float2(p.x * c - p.y * s, p.x * s + p.y * c); }

    static float hash(int3 p) {
        uint n = uint(p.x) * 73856093u ^ uint(p.y) * 19349663u ^ uint(p.z) * 83492791u;
        n = (n ^ (n >> 15)) * 0x2c1b3c6du; n = (n ^ (n >> 12)) * 0x297a2d39u;
        return float((n ^ (n >> 15)) >> 8) / 16777216.0;
    }
    static float noise(float3 p) {
        int3 i = int3(floor(p)); float3 f = fract(p); f = f * f * (3 - 2 * f);
        float4 a = float4(hash(i), hash(i + int3(0,1,0)), hash(i + int3(0,0,1)), hash(i + int3(0,1,1)));
        float4 b = float4(hash(i + int3(1,0,0)), hash(i + int3(1,1,0)), hash(i + int3(1,0,1)), hash(i + int3(1,1,1)));
        float4 x = mix(a, b, f.x); float2 y = mix(x.xz, x.yw, f.y);
        return mix(y.x, y.y, f.z);
    }
    static float clouds(float3 p) { return (noise(p) * 4 + noise(p * 2.03 + 7.1) * 2 + noise(p * 4.1 + 3.7)) / 7; }
    // Under one 8-bit step: hides the bands a dark gradient leaves.
    static float3 dither(float2 pixel) { return float3((hash(int3(int2(pixel), 1)) - 0.5) / 255); }

    // MARK: galaxy

    struct Flat { float4 position [[position]]; float2 at; };
    vertex Flat galaxyVertex(uint id [[vertex_id]]) {
        float2 p = float2((id << 1) & 2, id & 2);
        return { float4(p * 2 - 1, 0, 1), float2(p.x, 1 - p.y) - 0.5 };
    }
    fragment float4 galaxyFragment(Flat in [[stage_in]], constant Scene &s [[buffer(0)]], texture2d<float> image [[texture(0)]]) {
        constexpr sampler linear(filter::linear);
        float fill = max(s.size.x / s.mapSize.x, s.size.y / s.mapSize.y) * 1.05;
        float2 uv = in.at * s.size / (s.mapSize * fill) + 0.5 + s.drift;
        return float4(max(0.0, image.sample(linear, uv).rgb * s.galaxy + dither(in.position.xy)), 1);
    }

    // MARK: dots and strips

    struct Ink { float4 position [[position]]; float2 at; float half_; float soft; float4 color; };
    static Ink dotCorner(Mark m, uint id, constant Scene &s) {
        float2 p = (float2(id & 1, id >> 1) * 2 - 1) * (m.half_ + 1);
        return { project(m.at + p, s), p, m.half_, m.soft, m.color };
    }
    static Ink stripEdge(Mark m, float2 before, float2 after, uint id, constant Scene &s) {
        float2 along = after - before;
        float2 across = float2(-along.y, along.x) / max(length(along), 1e-4);
        float edge = (id & 1 ? 1 : -1) * (m.half_ + 1);
        return { project(m.at + across * edge, s), float2(edge, 0), m.half_, m.soft, m.color };
    }
    vertex Ink dotVertex(uint id [[vertex_id]], uint i [[instance_id]], constant Scene &s [[buffer(0)]], const device Mark *marks [[buffer(1)]]) {
        return dotCorner(marks[i], id, s);
    }
    vertex Ink stripVertex(uint id [[vertex_id]], constant Scene &s [[buffer(0)]], const device Mark *marks [[buffer(1)]], constant uint &count [[buffer(2)]]) {
        uint i = id / 2;
        return stripEdge(marks[i], marks[i == 0 ? 0 : i - 1].at, marks[min(i + 1, count - 1)].at, id, s);
    }

    // MARK: orbits

    // The same as SolarSystem.spot: x, y, depth toward the viewer and zoom.
    static float4 spot(float radius, float angle, float size) {
        float side = radius * cos(angle), deep = radius * sin(angle), z = deep * UPRIGHT, zoom = 1 / (1 - z / (size * 1.5));
        return float4((side * TILT.x + deep * LEAN * TILT.y) * zoom, (side * TILT.y - deep * LEAN * TILT.x) * zoom, z, zoom);
    }
    // Where the planet was when the sun was `behind` points back. `ages` are seconds since each lapse.
    static float4 wake(float behind, constant Trail &t, constant float *ages) {
        float ago = behind / t.speed, shake = 0;
        for (uint i = 0; i < t.lapses; i++) {
            float s = ages[i] - ago;
            if (s > 0) { shake += (1 - exp(-s * s * 2)) * exp(-s / 1.6); }
        }
        float4 at = spot(t.radius * (1 + 0.3 * min(1.0, shake) * sin(t.wave - ago * 3)), t.angle + behind * t.turn, t.size);
        at.x -= behind;
        return at;
    }
    vertex Ink trailVertex(uint id [[vertex_id]], constant Scene &s [[buffer(0)]], constant Trail &t [[buffer(1)]], constant float *ages [[buffer(2)]]) {
        float behind = (id / 2) * t.step;
        float4 at = wake(behind, t, ages);
        float gone = saturate((t.start - at.x) / (t.start + t.tail));
        float fade = gone < 0.5 ? 0.7 - 0.96 * gone : 0.44 * (1 - gone);
        // Only the stretch around the sun can pass in front of it.
        float front = behind > t.size * 0.6 ? 0 : saturate(0.5 + at.z / (t.sun * 0.6));
        float shown = min(1.0, fade * pow(at.w, 1.5)) * (t.near ? front : 1 - front);
        Mark m = { at.xy, 0.6 * pow(at.w, 1.6), 0, float4(t.color.rgb, t.color.a * shown) };
        return stripEdge(m, wake(max(0.0, behind - t.step), t, ages).xy, wake(behind + t.step, t, ages).xy, id, s);
    }
    vertex Ink rockVertex(uint id [[vertex_id]], uint i [[instance_id]], constant Scene &s [[buffer(0)]], const device Rock *rocks [[buffer(1)]], constant Drift &d [[buffer(2)]]) {
        Rock r = rocks[i];
        float4 at = spot(d.size * r.orbit, r.angle - d.time * r.rate, d.size);
        // Off the plane, along its normal.
        Mark m = { at.xy + r.off * d.size * float2(TILT.y, -TILT.x), r.half_ * at.w, 0, float4(r.color.rgb, r.color.a * min(1.3, at.w * at.w) * d.alpha) };
        Ink out = dotCorner(m, id, s);
        if ((at.z >= 0) != (d.part == 1)) { out.position = float4(2, 2, 0, 1); }
        return out;
    }
    vertex Ink starVertex(uint id [[vertex_id]], uint i [[instance_id]], constant Scene &s [[buffer(0)]], const device Star *stars [[buffer(1)]], constant Drift &d [[buffer(2)]]) {
        Star star = stars[i];
        float along = fmod(star.along - d.time * (4 + 22 * star.near), d.span);
        Mark m = { float2((along < 0 ? along + d.span : along) - d.span / 2, star.across), 0.5 + 0.9 * star.near, 0, float4(star.color.rgb, 0.3 + 0.7 * star.near) };
        bool shimmers = d.twinkling && star.near > 0.6;
        // Two beats that never line up read as shimmer rather than blinking.
        float light = shimmers ? 0.72 + 0.16 * sin(star.slow + d.time * (1.1 + star.beat)) + 0.12 * sin(star.fast + d.time * (2.3 + 1.7 * star.beat)) : 1;
        m.color.a *= light;
        if (d.part == 1) { m.half_ *= 6; m.soft = 2; m.color.a = 0.42 * light * star.near; }
        Ink out = dotCorner(m, id, s);
        if (d.part == 1 && !shimmers) { out.position = float4(2, 2, 0, 1); }
        return out;
    }
    fragment float4 inkFragment(Ink in [[stage_in]], constant Scene &s [[buffer(0)]]) {
        float d = length(in.at), a;
        if (in.soft > 1.5) { a = pow(saturate(1 - d / in.half_), 2); }
        else if (in.soft > 0.5) { a = pow(saturate(1 - d * d / (in.half_ * in.half_)), 2); }
        else { a = saturate((in.half_ - d) * s.scale + 0.5); }
        a *= in.color.a;
        return float4(in.color.rgb * a + (in.soft > 0.5 ? dither(in.position.xy) * step(0.002, a) : 0), a);
    }

    // MARK: globes

    struct Ball { float4 position [[position]]; float2 at; };
    vertex Ball globeVertex(uint id [[vertex_id]], constant Scene &s [[buffer(0)]], constant Globe &g [[buffer(1)]]) {
        float2 p = (float2(id & 1, id >> 1) * 2 - 1) * (g.rings > 0 ? 2.4 : 1.5);
        return { project(g.at + p * g.radius, s), turn(p, -g.angle) };
    }
    // C, B and A rings with the Cassini gap, at their real widths.
    static float4 ring(float rho, float blur) {
        float3 inner = float3(1.24, 1.53, 2.03), outer = float3(1.52, 1.95, 2.27);
        float3 in_ = smoothstep(inner - blur, inner + blur, float3(rho)) * (1 - smoothstep(outer - blur, outer + blur, float3(rho)));
        float grain = 0.88 + 0.24 * noise(float3(rho * 34, 1, 1));
        float3 c = float3(0.549, 0.494, 0.408) * in_.x + float3(0.902, 0.827, 0.675) * in_.y + float3(0.749, 0.682, 0.549) * in_.z;
        return float4(c / max(in_.x + in_.y + in_.z, 1e-3) * grain, saturate(dot(in_, float3(0.45, 0.9, 0.75))));
    }
    static float4 over(float4 top, float4 under) { return top + under * (1 - top.a); }

    fragment float4 globeFragment(Ball in [[stage_in]], constant Scene &s [[buffer(0)]], constant Globe &g [[buffer(1)]], texture2d_array<float> maps [[texture(0)]]) {
        constexpr sampler around(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float2 p = in.at;
        float3 light = g.light.xyz;
        float d = length(p), pixel = 1 / (g.radius * s.scale);

        float4 band = 0;
        if (g.rings > 0) {
            float rho = length(float2(p.x, p.y / LEAN));
            band = ring(rho, max(0.02, pixel));
            // The ball's shadow across the rings.
            float3 at = float3(p.x, p.y, p.y / LEAN * UPRIGHT);
            float toward = dot(at, light);
            float dark = toward < 0 ? 1 - smoothstep(0.92, 1.05, length(at - light * toward)) : 0;
            band.rgb *= 1 - 0.8 * dark;
            band.rgb *= band.a;
        }

        float cover = saturate((1 - d) / pixel + 0.5);
        float3 n = float3(p, sqrt(max(0.0, 1 - d * d)));
        if (d > 1) { n.xy /= d; }
        float lon = atan2(n.x, dot(n, SQUARE)) / (2 * M_PI_F) - g.spin;
        float lod = log2(max(1.0, maps.get_width() / (2 * M_PI_F * g.radius * s.scale)));
        float4 skin = maps.sample(around, float2(lon, 0.5 - 0.5 * dot(n, POLE)), uint(g.map), level(lod));
        // A little light wraps past the edge of the day, or it is a hard line on such small disks.
        float lit = smoothstep(-0.28, 1.0, dot(n, light));
        if (g.rings > 0) {
            // And the rings' shadow across the ball.
            float t = -dot(n, POLE) / (abs(dot(light, POLE)) < 1e-3 ? 1e-3 : dot(light, POLE));
            if (t > 0) { lit *= 1 - 0.75 * ring(length(n + light * t), 0.04).a; }
        }
        float3 rgb = skin.rgb * (1 - 0.68 * (1 - pow(lit, 0.6)));
        // The map keeps city lights in its alpha.
        rgb += float3(1, 0.78, 0.42) * (1 - skin.a) * (1 - smoothstep(0.02, 0.2, lit)) * 0.9;
        rgb += g.air.rgb * g.air.a * pow(1 - n.z, 2.5) * (0.12 + 0.88 * lit);
        float4 ball = float4(saturate(rgb), 1) * cover;

        float side = saturate(dot(float3(p / max(d, 1e-3), 0), light) + 0.35);
        float haze = d > 1 ? g.air.a * 0.7 * exp((1 - d) / 0.11) * side * (1 - smoothstep(1.2, 1.45, d)) : 0;
        float4 out = over(ball, float4(g.air.rgb, 1) * haze);
        out = p.y > 0 ? over(band, out) : over(out, band);
        return out * g.alpha;
    }

    // MARK: sun

    vertex Ball sunVertex(uint id [[vertex_id]], constant Scene &s [[buffer(0)]], constant Sun &sun [[buffer(1)]]) {
        float2 p = (float2(id & 1, id >> 1) * 2 - 1) * 6;
        return { project(p * sun.radius, s), turn(p, -sun.angle) };
    }
    fragment float4 sunFragment(Ball in [[stage_in]], constant Scene &s [[buffer(0)]], constant Sun &sun [[buffer(1)]], texture2d_array<float> maps [[texture(0)]]) {
        constexpr sampler around(filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float2 p = in.at;
        float d = length(p), t = sun.time;
        float cover = saturate((1 - d) * sun.radius * s.scale + 0.5);
        float4 out = 0;
        if (d > 0.97) {
            // Seen edge on, streamers reach furthest over the equator and stay short over the poles.
            float2 dir = p / d;
            float high = d - 1;
            float broad = clouds(float3(dir * 1.7, t * 0.035 - high * 0.25)), rays = clouds(float3(dir * 6.5, t * 0.05 - high * 0.35));
            float reach = (0.35 + 0.5 * dir.x * dir.x) * (0.35 + 1.5 * broad) * (0.55 + 0.9 * rays) * (0.6 + 0.9 * sun.energy);
            float glow = (0.30 + 0.34 * sun.energy) * exp(-max(0.0, high) / reach) + 0.07 * exp(-max(0.0, high) / 1.3);
            glow *= 1 - smoothstep(3.0, 5.8, d);
            float loop_ = smoothstep(0.56, 0.74, clouds(float3(dir * 4.2 + 9, t * 0.06))) * exp(-max(0.0, high) * 13) * (0.35 + 0.5 * sun.energy);
            float3 warm = mix(float3(1, 0.78, 0.50), float3(1, 0.95, 0.86), saturate(high * 1.1));
            out = float4(warm * glow, glow * 0.75);
            out = over(float4(float3(1, 0.42, 0.24) * loop_, loop_ * 0.6), out);
            out.rgb = saturate(out.rgb + dither(in.position.xy) * step(0.003, glow));
        }
        if (cover > 0) {
            float3 n = float3(p, sqrt(max(0.0, 1 - d * d)));
            float2 flat = turn(float2(n.x, dot(n, SQUARE)), sun.spin * 2 * M_PI_F);
            float3 q = float3(flat, dot(n, POLE));
            // Gas wells up and sinks: noise folded by slower noise.
            float fold = clouds(q * 2.6 + float3(0, t * 0.05, 0));
            float cells = clouds(q * 5.5 + fold * 2.4 + float3(t * 0.045, 0, -t * 0.06));
            float fine = noise(q * 17 + fold * 3 + t * 0.16);
            float heat = smoothstep(0.30, 0.68, cells * 0.74 + fine * 0.26);
            float3 rgb = mix(float3(1, 0.82, 0.53), float3(1, 1, 0.95), heat);
            float lon = atan2(n.x, dot(n, SQUARE)) / (2 * M_PI_F) - sun.spin;
            float spot = maps.sample(around, float2(lon, 0.5 - 0.5 * dot(n, POLE)), 0, level(0)).r;
            rgb = mix(rgb, float3(0.54, 0.29, 0.11), spot * 0.75);
            float rim = smoothstep(0.45, 0.9, d) * 0.5 + smoothstep(0.86, 1.0, d) * 0.38;
            rgb = mix(rgb, mix(float3(1, 0.80, 0.50), float3(0.95, 0.63, 0.30), smoothstep(0.85, 1.0, d)), rim);
            out = float4(rgb, 1) * cover + out * (1 - cover);
        }
        return out * sun.alpha;
    }
    """
}
#endif
