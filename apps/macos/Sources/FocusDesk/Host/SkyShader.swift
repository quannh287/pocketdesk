#if os(macOS)
/// Compiled when the first sky opens: `swift build` on older toolchains does not compile .metal files.
/// Lengths are points from the middle of the scene, y down, x along the sun's course.
enum SkyShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    // Same layout as the Swift structs in SkyRenderer.swift.
    struct Scene { float2 size; float2 course; float2 drift; float scale; float galaxy; float2 mapSize; float lens; };
    struct Mark { float2 at; float half_; float soft; float4 color; };
    struct Trail { float4 color; float radius, angle, turn, wave, speed, start, tail, size, sun, step; uint near, lapses; };
    struct Star { float4 color; float along, across, near, beat, slow, fast; };
    struct Rock { float4 color; float orbit, angle, rate, off, half_; };
    struct Drift { float time, span, size, alpha; uint twinkling, part; };
    struct Globe { float2 at; float radius; float angle; float4 light; float4 air; float map; float spin; float rings; float alpha; };
    struct Hole { float2 seeds, shares; float unit, energy, shake, wave, alpha; };
    struct Crumb { float4 color; float way, rate, from, angle, lean, node, half_; };
    struct Ship { float2 at; float radius, spin, sway, alpha; };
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
        float2 at = in.at * s.size;
        // A hole in the middle bends what is behind it: each spot shows light from closer in, and from the far side near the hole.
        at *= 1 - s.lens * s.lens / max(dot(at, at), 0.1 * s.lens * s.lens + 1e-3);
        float2 uv = at / (s.mapSize * fill) + 0.5 + s.drift;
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

    // Where something behind the hole is seen; `ring` is the square of the radius it would show as when right behind.
    static float2 aside(float2 p, float ring) {
        float d = max(length(p), 1e-3);
        return p * (d + sqrt(d * d + 4 * ring)) / (2 * d);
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
        m.at = aside(m.at, s.lens * s.lens);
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

    // MARK: black hole

    // Sine and cosine of how far the eye is above the disk: much higher and the arch becomes a plain ring.
    constant float2 RISE = float2(0.2079, 0.9781);
    constant float SHADOW = 2.598076, REACH = 24, INNER = 2.35, OUTER = 20, WIDE = 21;

    vertex Ball holeVertex(uint id [[vertex_id]], constant Scene &s [[buffer(0)]], constant Hole &h [[buffer(1)]]) {
        float2 p = (float2(id & 1, id >> 1) * 2 - 1) * WIDE;
        return { project(p * h.unit, s), float2(p.x, -p.y) };
    }

    // The gas unrolled: once around across, distance from the centre down. Broad patches, rings, billows, and how high the plane is there.
    // Worked out once; a frame only winds it up and pulls it in.
    constant float LOW = 1.2, SPAN = 21.5;
    kernel void gasMap(uint2 cell [[thread_position_in_grid]], texture2d<float, access::write> map [[texture(0)]]) {
        float2 at = (float2(cell) + 0.5) / float2(map.get_width(), map.get_height());
        float along = LOW + at.y * SPAN;
        float2 dir = float2(cos(at.x * 2 * M_PI_F), sin(at.x * 2 * M_PI_F)), flat = dir * along;
        float broad = noise(float3(dir * 1.9, along * 0.9));
        // Further out rings give way to billows: the same gas, pushed about by slower gas.
        float push = (broad - 0.5) * 1.6 * smoothstep(3.0, 7.0, along);
        float rings = noise(float3(dir * 2.6, along * 3.4 + push + 40)) * 0.4 + noise(float3(dir * 5.5, along * 9 + push * 3 + 90)) * 0.35
            + noise(float3(dir * 11, along * 22 + push * 5 + 160)) * 0.25;
        float puff = noise(float3(flat * 0.8 + push, 5)) * 0.4 + noise(float3(flat * 2.1 + push * 2, 13)) * 0.3
            + noise(float3(flat * 5.3 + push * 3, 29)) * 0.2 + noise(float3(flat * 12.0, 47)) * 0.1;
        float high = (noise(float3(flat * 0.55, 3)) + 0.5 * noise(float3(flat * 1.5, 9))) / 1.5;
        map.write(float4(broad, rings, puff, high), cell);
    }

    // Gas `r` from the centre at `angle`: light, and how much it covers. `blur` and `wide` are what one pixel spans outward and around.
    // `facing` is 1 on the side toward the eye, -1 behind the hole.
    static float4 gas(float r, float angle, float facing, float blur, float wide, constant Hole &h, texture2d<float> map) {
        constexpr sampler wound(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge, max_anisotropy(8));
        r *= 1 + 0.07 * h.shake * sin(h.wave - r * 1.6);
        float3 light = 0;
        for (int i = 0; i < 2; i++) {
            float age = (h.shares[i] - 0.5) * 26, spun = age * 2.2 * pow(r, -1.5);
            // Each layer starts turned another way, so the loop does not show.
            float around = angle - spun + 1.6 * log(r) + h.seeds[i] * 2.39996;
            float twist = (1.5 * spun + 1.6) / r;
            float2 at = float2(around / (2 * M_PI_F), (r + age * 0.05 - LOW) / SPAN);
            float2 outward = blur * float2(twist / (2 * M_PI_F), 1 / SPAN);
            light += map.sample(wound, at, gradient2d(float2(wide / (2 * M_PI_F), 0), outward)).xyz * (1 - abs(2 * h.shares[i] - 1));
        }
        float loose = smoothstep(3.0, 7.5, r);
        float streak = smoothstep(0.28, 0.72, mix(light.x * 0.2 + light.y * 0.8, light.y * 0.45 + light.z * 0.55, loose));
        float billow = smoothstep(0.34, 0.64, light.z);
        // How far out the gas still glows; past that it is smoke that only dims what is behind.
        float lit = 1 - smoothstep(6.5, 17.0, r + 6 * (light.z - 0.5) + 2.5 * (light.x - 0.5));
        float thick = 1 - smoothstep(8.0, OUTER, r + 9 * (light.z - 0.5));
        float shown = smoothstep(INNER, INNER + max(0.12, 2 * blur), r) * thick;
        float heat = 1 - smoothstep(INNER, 9.0, r + 2 * (light.x - 0.5));
        // The far side shows its hot inner face; the near side is seen through its own cooler gas.
        float shade = smoothstep(-0.1, 0.75, facing) * smoothstep(2.6, 4.6, r);
        float3 rgb = mix(float3(0.52, 0.17, 0.07), float3(1.0, 0.55, 0.29), saturate(heat * 0.65 + streak * 0.55 - shade * 0.25));
        rgb = mix(rgb, float3(1, 0.91, 0.82), saturate(heat * 1.3 - 0.45 + 0.6 * (streak - 0.5) - shade * 0.75));
        rgb = mix(rgb, float3(0.90, 0.88, 0.96), smoothstep(4.0, INNER, r) * 0.6);
        float bright = (0.10 + 0.95 * streak + 0.30 * heat * heat) * mix(1.0, 0.25 + 0.75 * billow, loose) * (0.55 + 0.55 * heat) * lit * (1 + 0.25 * shade);
        bright *= (0.85 + 0.4 * h.energy) * (1 - 0.3 * h.shake);
        float cover = saturate(mix(0.45 + 0.5 * streak + 0.3 * heat, 0.25 + 0.75 * billow, loose));
        return float4(saturate(rgb * bright) * min(1.0, cover + 0.15), cover) * shown;
    }

    // 1/distance of a ray after it has turned this far around the hole.
    static float ray(texture2d<float> paths, float turned, float row) {
        constexpr sampler table(filter::linear, address::clamp_to_edge);
        float2 cells = float2(paths.get_width(), paths.get_height());
        return paths.sample(table, float2(mix(0.5, cells.x - 0.5, turned / (2 * M_PI_F)), row) / cells).r;
    }

    fragment float4 holeFragment(Ball in [[stage_in]], constant Scene &s [[buffer(0)]], constant Hole &h [[buffer(1)]], texture2d<float> paths [[texture(1)]], texture2d<float> map [[texture(2)]]) {
        float2 p = in.at;
        float b = max(length(p), 1e-3), pixel = 1 / (h.unit * s.scale);
        // The eye, and where this ray passes the centre; the disk lies flat, y up.
        float3 eye = float3(0, RISE.x, RISE.y), side = float3(p.x, p.y * RISE.y, -p.y * RISE.x) / b;
        float across = b < SHADOW ? 0.5 - 0.5 * sqrt(1 - b / SHADOW) : 0.5 + 0.5 * sqrt(min(1.0, (b - SHADOW) / (REACH - SHADOW)));
        float rows = paths.get_height(), row = b < SHADOW ? mix(0.5, rows / 2 - 0.5, across * 2) : mix(rows / 2 + 0.5, rows - 0.5, across * 2 - 1);
        constexpr sampler level_(filter::linear, mip_filter::nearest, s_address::repeat, t_address::clamp_to_edge);
        float4 out = 0;
        // Every ray meets the disk's plane each half turn: first the top, then, bent right around, the underside.
        for (int i = 0; i < 2; i++) {
            float turned = atan2(RISE.x, -side.y) + i * M_PI_F;
            float near = ray(paths, turned, row);
            float3 hit = eye * cos(turned) + side * sin(turned);
            // Far out the gas is not flat: look again where the plane would be at its height there.
            float r0 = 1 / clamp(near, 0.05, 1.0);
            if (near > 0.045 && r0 > 3) {
                float high = 0.085 * smoothstep(3.0, 9.0, r0) * 1.5 * (map.sample(level_, float2(atan2(hit.z, hit.x) / (2 * M_PI_F), (r0 - LOW) / SPAN), level(1)).w - 0.5);
                turned = atan2(RISE.x - high, -side.y) + i * M_PI_F;
                near = ray(paths, turned, row);
                hit = eye * cos(turned) + side * sin(turned);
            }
            float blur = fwidth(near) / max(near * near, 1e-4);
            float2 turnX = dfdx(hit.xz), turnY = dfdy(hit.xz);
            float wide = length(float2(determinant(float2x2(hit.xz, turnX)), determinant(float2x2(hit.xz, turnY)))) / max(dot(hit.xz, hit.xz), 1e-4);
            if (near < 1 / (OUTER + 4) || near > 1 / INNER) { continue; }
            out = over(out, gas(1 / near, atan2(hit.z, hit.x), hit.z, blur, wide, h, map));
        }
        float front = out.a, dark = saturate((SHADOW - b) / pixel + 0.5);
        out = over(out, float4(0, 0, 0, dark));
        // Light that circled the hole before it left.
        float line = max(0.03, 0.8 * pixel), off = (b - SHADOW - line) / line;
        float ring = exp(-off * off) * (0.55 + 0.25 * h.energy) * (1 - 0.85 * front);
        out += float4(float3(1, 0.88, 0.76) * ring, ring);
        float glow = (0.10 + 0.10 * h.energy) * exp(-max(0.0, length(p * float2(0.62, 1)) - 3.2) / 1.9) * (1 - smoothstep(8.0, 11.0, b)) * (1 - dark);
        out.rgb += float3(1, 0.66, 0.44) * glow + dither(in.position.xy) * step(0.003, glow);
        out.a = saturate(out.a + glow * 0.5);
        return saturate(out) * h.alpha;
    }

    // Falls faster and turns faster the closer it is; `way` runs 0...1. xy as seen, z toward the eye, w the distance left.
    static float4 fall(Crumb c, float way, constant Hole &h) {
        float left = sqrt(saturate(1 - way));
        float r = mix(INNER + 0.6, c.from, left) * (1 + 0.14 * h.shake * sin(h.wave + c.angle));
        float angle = c.angle + 2.3 * log(c.from / r), lean = c.lean * smoothstep(5.0, 24.0, r);
        float3 q = float3(cos(angle), sin(angle - c.node) * sin(lean), sin(angle)) * r;
        float2 seen = float2(q.x, q.y * RISE.y - q.z * RISE.x);
        float z = q.z * RISE.y + q.y * RISE.x;
        return float4(aside(seen, 2 * max(0.0, -z)) * float2(1, -1) * h.unit, z, r);
    }
    vertex Ink crumbVertex(uint id [[vertex_id]], uint i [[instance_id]], constant Scene &s [[buffer(0)]], const device Crumb *crumbs [[buffer(1)]], constant Hole &h [[buffer(2)]], constant Drift &d [[buffer(3)]]) {
        Crumb c = crumbs[i];
        float way = fract(c.way + d.time * c.rate);
        // Pulled into a longer thread the closer it gets.
        float step_ = 0.0002 + 0.005 * way * way * way, back = (id / 2) * step_;
        float4 head = fall(c, way, h), at = fall(c, max(0.0, way - back), h);
        float warm = 1 - smoothstep(6.0, 15.0, at.w);
        float shown = smoothstep(0.0, 0.12, way) * (1 - smoothstep(0.965, 1.0, way)) * pow(saturate(1 - back / (step_ * 23)), 1.5) * (1 - 0.4 * h.shake);
        // The dark middle is where the eyes rest.
        shown *= smoothstep(SHADOW * 1.05, SHADOW * 1.7, length(at.xy) / h.unit);
        // Round in front, thin at the end.
        float round_ = back == 0 ? 0 : min(1.0, sqrt(length(at.xy - head.xy) / c.half_));
        Mark m = { at.xy, c.half_ * round_ * (1 - 0.8 * back / (step_ * 23)), 0, float4(mix(c.color.rgb, float3(1, 0.74, 0.5), warm), c.color.a * shown * h.alpha) };
        Ink out = stripEdge(m, fall(c, max(0.0, way - back + step_ * 0.5), h).xy, fall(c, max(0.0, way - back - step_ * 0.5), h).xy, id, s);
        if ((head.z >= 0) != (d.part == 1)) { out.position = float4(2, 2, 0, 1); }
        return out;
    }

    // MARK: ship

    static float box(float3 p, float3 half_, float round_) {
        float3 q = abs(p) - half_ + round_;
        return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0) - round_;
    }
    // A ring of twelve cabins around a hub with a lander on it; the ring's radius is 1, its axis z.
    static float hull(float3 p) {
        float r = length(p.xy), sector = M_PI_F / 6, a = atan2(p.y, p.x), n = round(a / sector);
        float2 local = float2(r * cos(a - n * sector) - 1, r * sin(a - n * sector));
        bool big = (int(n) + 12) % 3 == 0;
        float cabin = box(float3(local, p.z), big ? float3(0.125, 0.165, 0.17) : float3(0.09, 0.185, 0.10), 0.025);
        float tank = big ? box(float3(local, abs(p.z) - 0.19), float3(0.07, 0.07, 0.05), 0.02) : 1;
        float tube = length(float2(r - 1, p.z)) - 0.05;
        float spokes = min(box(p, float3(0.98, 0.028, 0.028), 0.01), box(p, float3(0.028, 0.98, 0.028), 0.01));
        float hub = min(box(p, float3(0.15, 0.15, 0.13), 0.04), length(float2(length(p.xy), max(abs(p.z) - 0.27, 0.0))) - 0.07);
        float lander = box(p - float3(0, 0, 0.33), float3(0.10, 0.22 - 0.25 * abs(p.x), 0.045), 0.02);
        return min(min(min(cabin, tank), tube), min(spokes, min(hub, lander)));
    }
    static float3 swing(float3 p, constant Ship &ship) {
        p.yz = turn(p.yz, 0.95 + 0.10 * sin(ship.sway));
        p.xz = turn(p.xz, 0.42 + 0.08 * cos(ship.sway * 0.7));
        p.xy = turn(p.xy, ship.spin);
        return p;
    }

    vertex Ball shipVertex(uint id [[vertex_id]], constant Scene &s [[buffer(0)]], constant Ship &ship [[buffer(1)]]) {
        float2 p = (float2(id & 1, id >> 1) * 2 - 1) * 1.35;
        return { project(ship.at + p * ship.radius, s), float2(p.x, -p.y) };
    }
    fragment float4 shipFragment(Ball in [[stage_in]], constant Scene &s [[buffer(0)]], constant Ship &ship [[buffer(1)]]) {
        float pixel = 1 / (ship.radius * s.scale), far = 0, closest = 1, best = 0;
        for (int i = 0; i < 48 && far < 2.8; i++) {
            float d = hull(swing(float3(in.at, 1.4 - far), ship));
            if (d < closest) { closest = d; best = far; }
            if (d < 0.002) { break; }
            far += d * 0.85;
        }
        float cover = saturate(1 - closest / pixel);
        if (cover <= 0) { return 0; }
        float3 p = float3(in.at, 1.4 - best);
        float2 e = float2(max(0.004, pixel * 0.5), 0);
        float3 n = normalize(float3(hull(swing(p + e.xyy, ship)) - hull(swing(p - e.xyy, ship)), hull(swing(p + e.yxy, ship)) - hull(swing(p - e.yxy, ship)),
                                    hull(swing(p + e.yyx, ship)) - hull(swing(p - e.yyx, ship))) + 1e-6);
        // The disk is the lamp; a little cool starlight from the other side keeps the hull readable.
        float3 lamp = normalize(float3(-ship.at.x, ship.at.y, ship.radius * 0.8)), stars = normalize(float3(-lamp.x * 0.6, 0.7, 0.7));
        float shadow = 1;
        for (int i = 1; i <= 6; i++) { shadow = min(shadow, saturate(0.25 + 9 * hull(swing(p + n * 0.02 + lamp * 0.11 * i, ship)) / i)); }
        float3 q = swing(p, ship);
        float panels = 0.72 + 0.28 * noise(floor(q * float3(13, 13, 9)) * 1.7 + 0.5);
        float3 rgb = panels * (float3(1.0, 0.68, 0.44) * 1.35 * saturate(dot(n, lamp)) * shadow + float3(0.50, 0.60, 0.78) * (0.16 + 0.55 * saturate(dot(n, stars))));
        rgb += float3(1, 0.80, 0.62) * 0.35 * pow(1 - saturate(n.z), 3) * saturate(dot(n, lamp) + 0.3);
        cover *= ship.alpha;
        return float4(saturate(rgb) * cover, cover);
    }
    """
}
#endif
