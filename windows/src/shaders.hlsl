cbuffer Uniforms : register(b0) {
    float2 viewSize;
    float scale;
    float time;
    float columnWidth;
    int columnCount;
    float pileTop;
    int occluderCount;
    float2 origin;
    float pileBottom;
    int heightOffset;
    float4 light;
    float4 shadowTint;
    float4 rim;
    // The cursor's glow: where it is, how far it reaches and how bright it is.
    float4 lantern;
    // How far everything is jolted: x and y.
    float4 shake;
    // The pumpkins' candles: where each burns, how far its light reaches and how bright it is.
    float4 pumpkins[3];
    float4 occluders[16];
    // One while leaves fall instead of snow.
    float autumn;
    // One while the leaves are cherry blossom petals.
    float blossom;
    // One while fallen leaves wither away.
    float wilt;
    float minecraft_snow;
    float dynamic_lighting;
    float light_intensity;
    float2 _pad_light;
    float4 light_color;
    float4 lights[16];
};

Buffer<float> heights : register(t0);
Texture2D<float4> pileTexture : register(t5);
SamplerState bordered : register(s1);
SamplerState repeatSampler : register(s2);

static const float3 candle = float3(1.0, 0.62, 0.26);

float dynamicGlowAt(float2 worldPos) {
    if (dynamic_lighting < 0.5) return 0.0;
    float g = 0.0;
    [unroll]
    for (int k = 0; k < 16; k++) {
        float4 L = lights[k];
        if (L.w > 0.5) {
            float2 d = worldPos - L.xy;
            float kind = L.w;
            if (kind < 1.5 || (kind > 3.5 && kind < 4.5)) {
                // HangingLamp (1.0) or FloodLight (4.0): volumetric beam + soft atmospheric scatter
                bool flood = kind > 3.5;
                float r = flood ? 360.0 : 270.0;
                float ang = L.z;
                float cs = cos(-ang);
                float sn = sin(-ang);
                float2 dr = float2(d.x * cs - d.y * sn, d.x * sn + d.y * cs);
                float dy = -dr.y;
                float bulb = exp(-dot(dr, dr) / (0.018 * r * r)) * 0.45 * smoothstep(-4.0, 10.0, dy);
                float cone = 0.0;
                if (dy > -2.0) {
                    float dy_pos = max(dy, 0.0);
                    float spread = flood ? 0.74 : 0.50;
                    float cone_w = (flood ? 24.0 : 18.0) + dy_pos * spread;
                    float feather = (flood ? 22.0 : 16.0) + dy_pos * 0.16;
                    float radial = smoothstep(cone_w + feather, max(cone_w - 6.0, 0.0), abs(dr.x));
                    float vert = exp(-dy_pos / (r * (flood ? 3.4 : 2.8))) * smoothstep(-2.0, 12.0, dy);
                    cone = radial * vert;
                }
                float mist = exp(-dot(dr, dr) / (0.14 * r * r)) * 0.20 * smoothstep(-10.0, 40.0, dy);
                g += max(max(bulb, cone), mist);
            } else if (kind < 2.5) {
                // PointLight (2.0): rich multi-stage radial glow with velvety inverse-square tail
                float r = 290.0;
                float dist2 = dot(d, d);
                float inner = exp(-dist2 / (0.022 * r * r)) * 0.65;
                float mid = exp(-dist2 / (0.12 * r * r)) * 0.78;
                float outer = exp(-dist2 / (0.42 * r * r)) * 0.34;
                g += inner + mid + outer;
            } else if (kind < 3.5) {
                // StreetLamp (3.0): warm 360 upper halo + wide downward street pool
                float r = 310.0;
                float halo = exp(-dot(d, d) / (0.09 * r * r)) * 0.72;
                float cone = 0.0;
                float dy = -d.y;
                if (dy > -12.0) {
                    float dy_pos = max(dy + 12.0, 0.0);
                    float cone_w = 28.0 + dy_pos * 0.56;
                    float feather = 24.0 + dy_pos * 0.18;
                    float radial = smoothstep(cone_w + feather, max(cone_w - 6.0, 0.0), abs(d.x));
                    float vert = exp(-dy_pos / (r * 2.9)) * smoothstep(-12.0, 18.0, dy);
                    cone = radial * vert * 0.98;
                }
                g += max(halo, cone);
            }
        }
    }
    return saturate(g * light_intensity);
}

float dynamicDarkScale(float2 worldPos) {
    if (dynamic_lighting < 0.5) return 1.0;
    return lerp(0.24, 1.15, dynamicGlowAt(worldPos));
}

float hash(float2 p) {
    p = frac(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return frac(p.x * p.y);
}

float smoothNoise(float x) {
    float i = floor(x);
    float f = frac(x);
    return lerp(hash(float2(i, 0.0)), hash(float2(i + 1.0, 0.0)), f * f * (3.0 - 2.0 * f));
}

// Packed, irregular ice crystals: three octaves of value noise, for snow that reads as grainy
// rather than as a set of smooth plastic spheres.
float snowNoise(float2 uv) {
    float2 i = floor(uv), f = frac(uv);
    float2 u = f * f * (3.0 - 2.0 * f);
    return lerp(lerp(hash(i), hash(i + float2(1.0, 0.0)), u.x),
                lerp(hash(i + float2(0.0, 1.0)), hash(i + float2(1.0, 1.0)), u.x), u.y);
}

float snowGrain(float2 uv) {
    return snowNoise(uv) * 0.55 + snowNoise(uv * 2.37 + 17.3) * 0.30 + snowNoise(uv * 5.13 + 41.7) * 0.15;
}

// Blush, soft pink, pink or nearly white, a little lighter or darker.
float3 petalColor(float seed) {
    // A digitized flower's colour half way out along its petals, a little lighter or darker.
    return PETAL_RINGS[petalTone(seed) * 3 + 1] * (0.94 + 0.08 * frac(seed * 31.7));
}

// The tan a fallen petal turns as it withers.
float3 withered(float seed) {
    return float3(0.78, 0.6, 0.49) * (0.86 + 0.18 * frac(seed * 17.3));
}

// Fallen leaves lying every which way, `petals` of them petals and only `density` of them there at all: the topmost
// at each point shows, the gaps between them in shadow. Alpha is one where a leaf lies, zero in a gap.
float4 litterAt(float2 at, float petals, float density) {
    // The grid holds still across a heap: it changes only where the heap turns from mostly leaves to mostly petals.
    float spacing = petals > 0.5 ? 4.6 : 6.5;
    float2 cell = floor(at / spacing);
    float top = -1.0;
    float margin = 0.0;
    bool petal = petals > 0.5;
    float3 color = lerp(float3(0.34, 0.19, 0.08), float3(0.86, 0.68, 0.74), petals);
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            for (int k = 0; k < 3; k++) {
                float2 c = cell + float2(i, j) + float(k) * 0.37;
                if (hash(c + 13.7) >= density) continue;
                bool p = hash(c + 17.3) < petals;
                float2 d = at - (cell + float2(i, j) + float2(hash(c + 7.1), hash(c + 3.3))) * spacing;
                float angle = hash(c + 11.7) * 6.2832;
                float2 q = float2(cos(angle) * d.x + sin(angle) * d.y, -sin(angle) * d.x + cos(angle) * d.y);
                float size = p ? 3.2 + 1.6 * hash(c + 2.9) : 3.8 + 2.4 * hash(c + 2.9);
                float t = q.x / size;
                float inside = (1.0 - t * t) * size * 0.62 - abs(q.y);
                // A leaf is one of those cut from photos, in its own colours from the middle out. Most cells' leaves
                // lie too far off to cover this point: a glance at the distance spares looking their outlines up.
                int kind = 0;
                float2 l = float2(0.0, 0.0);
                float reach = 1.0;
                if (!p) {
                    inside = -1.0;
                    if (dot(q, q) < size * size * LEAF_BOUND) {
                        kind = leafKind(hash(c + 0.5));
                        l = q / size - float2(LEAF_FRAME[kind].x, 0.0);
                        float far = length(l);
                        if (far < LEAF_EXTENT[kind].x) {
                            reach = leafReach(kind, atan2(l.y, l.x));
                            inside = (reach - far) * size;
                        }
                    }
                }
                float z = hash(c + 5.9);
                if (inside > 0.0 && z > top) {
                    top = z;
                    margin = inside;
                    petal = p;
                    float outward = saturate(length(l) / max(reach, 1e-3));
                    float3 middle = LEAF_RINGS[kind * 3], halfway = LEAF_RINGS[kind * 3 + 1], rim = LEAF_RINGS[kind * 3 + 2];
                    float3 leaf = (outward < 0.5 ? lerp(middle, halfway, outward * 2.0) : lerp(halfway, rim, outward * 2.0 - 1.0))
                        * (0.86 + 0.26 * frac(hash(c + 0.5) * 31.7));
                    color = p ? petalColor(hash(c + 0.5)) : leaf;
                    // Petals that have lain a while are withering.
                    if (p && hash(c + 9.1) < 0.35 * wilt) {
                        color = lerp(color, withered(hash(c + 0.5)), 0.3 + 0.6 * hash(c + 4.4));
                    }
                }
            }
        }
    }
    return float4(color * (petal ? 0.8 + 0.2 * smoothstep(0.0, 0.3, margin) : 0.7 + 0.3 * smoothstep(0.0, 0.7, margin)), top >= 0.0 ? 1.0 : 0.0);
}

float3 litter(float2 at) {
    return litterAt(at, blossom, 1.0).rgb;
}

// A cherry blossom petal, as `leafAt` draws a leaf, its outline smoothed over `edge`: narrow at its base, broadest near
// its rounded tip, which is notched in the middle, and pinker toward the base. It browns from its edges in as it
// withers by `wither`.
float4 petalAt(float2 r, float seed, float flip, float alpha, float warm, float wither, float edge) {
    float t = (r.x + 0.9) / 1.8;
    float width = 0.84 * (0.9 + 0.2 * frac(seed * 5.3));
    float halfWidth = width * pow(saturate(t), 0.5) * sqrt(saturate(1.0 - pow(saturate(t), 5.0)));
    // Its tip, from one of the petals digitized from photos, notched, uneven, a little lopsided: how far it reaches
    // from the petal's base in each direction, as it was measured from the middle of its flower.
    float2 fromBase = r - float2(-0.9, 0.0);
    float tip = 1.8 * petalEdge(petalShape(seed), atan2(fromBase.y, fromBase.x) / 0.55) - length(fromBase);
    float inside = min(min(halfWidth - abs(r.y), tip), t * 0.5);
    float a = smoothstep(-edge, edge, inside) * alpha;
    int tone = petalTone(seed);
    float3 color = t < 0.5 ? lerp(PETAL_RINGS[tone * 3], PETAL_RINGS[tone * 3 + 1], saturate(t * 2.0))
                         : lerp(PETAL_RINGS[tone * 3 + 1], PETAL_RINGS[tone * 3 + 2], saturate(t * 2.0 - 1.0));
    color *= 0.94 + 0.08 * frac(seed * 31.7);
    color *= 0.9 + 0.1 * smoothstep(0.0, 0.12, inside);
    // Its fine veins show only where the petal is drawn big enough to hold them; small, they only blur it.
    float detail = smoothstep(0.03, 0.012, edge);
    float vein = 0.5 + 0.5 * cos(atan2(r.y, r.x + 0.9) * 26.0);
    color *= 1.0 - 0.035 * vein * smoothstep(0.1, 0.5, t) * detail;
    // A slightly darker line a pixel wide all round: the outline reads crisp however small the petal.
    color = lerp(color, color * 0.86, 1.0 - smoothstep(edge * 0.6, edge * 1.6, inside));
    float rim = 1.0 - smoothstep(0.0, 0.35, inside);
    color = lerp(color, withered(seed) * (0.85 + 0.15 * smoothstep(0.0, 0.2, inside)), saturate(wither * (0.6 + rim)) * 0.9);
    if (flip < 0.0) {
        color = lerp(color, float3(0.98, 0.9, 0.92), 0.25) * 0.94;
    }
    // Turned to the light for a moment as it tumbles, the thin petal glows pink with the daylight through it.
    float through = pow(saturate((-flip - 0.75) / 0.25), 2.0) * (1.0 - wither) * dot(light.rgb, float3(0.333, 0.333, 0.333));
    color = lerp(color, float3(1.0, 0.6, 0.76), through * 0.5) * (1.0 + 0.12 * through);
    color *= (0.86 + 0.14 * abs(flip)) * lerp(float3(1.0, 1.0, 1.0), light.rgb, 0.4);
    color = lerp(color, candle, warm * 0.45);
    return float4(color * a, a);
}

// Lays `top` over `under`, both premultiplied.
float4 over(float4 top, float4 under) {
    return top + under * (1.0 - top.a);
}

// A cherry blossom petal tumbling about its length, `r` running along it from base to tip and across it on the screen,
// `px` points of it to a pixel. It curves across like a spoon: turned edge on it shows as a bowed sliver, and turned
// further, the inside of the curve. `sense` is which way it is tumbling, and so which way the curve bows.
float4 curledPetalAt(float2 r, float seed, float turn, float flip, float sense, float alpha, float warm, float wither, float px) {
    const float curl = 0.35;
    float c = flip >= 0.0 ? max(flip, 0.2) : min(flip, -0.2);
    float s = sense * sqrt(saturate(1.0 - c * c));
    // The point `y` across the petal shows at y c - curl y² s: find the points that show here, nearest first.
    float A = curl * s;
    float disc = c * c - 4.0 * A * r.y;
    float root = sqrt(max(disc, 0.0));
    float2 ys = abs(A) > 1e-4 ? float2(c + root, c - root) / (2.0 * A) : float2(r.y / c, 1e3);
    float2 depth = ys * s + curl * ys * ys * c;
    ys = depth.y > depth.x ? ys.yx : ys;
    float4 color = float4(0.0, 0.0, 0.0, 0.0);
    [unroll]
    for (int i = 0; i < 2; i++) {
        float y = i == 0 ? ys.x : ys.y;
        // Which side of the petal shows there, and how squarely: across it, a pixel spans that much more of it.
        float facing = clamp(c - 2.0 * curl * y * s, -1.0, 1.0);
        float edge = px * (0.5 + 0.5 / max(abs(facing), 0.2));
        float hit = step(0.0, disc) * step(abs(y), 1.2);
        float4 piece = petalAt(float2(r.x, y), seed, facing, alpha, warm, wither, edge);
        // The side turned to the light is brighter, the other in shade, and the light moves over it as it tumbles;
        // lit from behind, the thin petal glows pink.
        float across = -2.0 * curl * y * c - s;
        float3 normal = normalize(float3(across * float2(-sin(turn), cos(turn)), c - 2.0 * curl * y * s));
        float lit = dot(normal.z >= 0.0 ? normal : -normal, normalize(float3(-0.35, 0.75, 0.55)));
        piece.rgb *= lerp(float3(0.88, 0.78, 0.86), float3(1.06, 1.04, 1.05), saturate(lit));
        piece.rgb = lerp(piece.rgb, float3(1.0, 0.62, 0.78) * piece.a, saturate(-lit) * 0.3);
        color = over(color, piece * hit);
    }
    return color;
}

// One side of a whole cherry blossom's cup, at `uv` across it, `px` of it to a pixel: a petal, or on its face the deep
// pink heart, pink stamens and orange anthers, on its back the calyx; lit by how the cup there turns to the light.
float4 blossomAt(float2 uv, float3 normal, float seed, float spin, float nz, float alpha, float warm, float wither, float px) {
    float2 l = float2(cos(spin) * uv.x + sin(spin) * uv.y, -sin(spin) * uv.x + cos(spin) * uv.y);
    float a = atan2(l.y, l.x);
    float k = round(a / 1.2566);
    float2 q = float2(cos(k * 1.2566) * l.x + sin(k * 1.2566) * l.y, -sin(k * 1.2566) * l.x + cos(k * 1.2566) * l.y);
    float front = normal.z >= 0.0 ? 1.0 : -1.0;
    float4 color = petalAt((q - float2(0.5, 0.0)) * float2(2.5, 2.0), seed, front * abs(nz), alpha, warm, wither, px * 2.25);
    float facing = dot(normal * front, normalize(float3(-0.35, 0.75, 0.55)));
    // Deep in the cup, round the heart, little light reaches; where light comes through from behind, it glows.
    color.rgb *= (0.74 + 0.36 * saturate(facing)) * (0.82 + 0.18 * smoothstep(0.1, 0.55, length(uv)));
    color.rgb = lerp(color.rgb, float3(1.0, 0.62, 0.78) * color.a, saturate(-facing) * 0.35);

    float d = length(l);
    float3 lit = (0.86 + 0.14 * abs(nz)) * lerp(float3(1.0, 1.0, 1.0), light.rgb, 0.4);
    if (front > 0.0) {
        float ray = cos(a * 16.0 + seed * 13.0);
        float stamens = smoothstep(0.75, 1.0, ray) * smoothstep(0.38, 0.3, d) * smoothstep(0.06, 0.1, d) * 0.7 * alpha;
        color = over(float4(lerp(float3(0.93, 0.46, 0.62), float3(0.66, 0.42, 0.36), wither) * lit * stamens, stamens), color);
        float tip = 0.3 + 0.1 * frac(sin(floor(a * 16.0 / 6.2832 + 0.5) * 12.9898 + seed * 78.2) * 43758.5);
        float anthers = smoothstep(0.92, 1.0, ray) * smoothstep(0.05, 0.02, abs(d - tip)) * alpha;
        color = over(float4(lerp(float3(0.97, 0.62, 0.22), float3(0.66, 0.5, 0.32), wither) * lit * anthers, anthers), color);
    }
    float heart = smoothstep(px, -px, d - (front > 0.0 ? 0.1 : 0.14)) * alpha;
    float3 middle = front > 0.0 ? lerp(float3(0.78, 0.2, 0.42), float3(0.55, 0.3, 0.26), wither) : float3(0.5, 0.18, 0.2);
    return over(float4(lerp(middle * lit, candle, warm * 0.45) * heart, heart), color);
}

// A whole cherry blossom on its stalk, `p` running across it from -1 to 1, `px` of it to a pixel. Its five petals curve
// up into a cup, tilted so its face looks `face` toward us, below zero away, with the face's normal pointing
// `direction` on the screen; `spin` turns it about that normal. Through the gaps between the near petals the far side
// of the cup shows.
float4 flowerAt(float2 p, float seed, float spin, float face, float direction, float alpha, float warm, float wither, float px) {
    float nz = face >= 0.0 ? max(face, 0.12) : min(face, -0.12);
    float side = sqrt(saturate(1.0 - nz * nz));
    float2 along = float2(cos(direction), sin(direction));
    float2 across = float2(-along.y, along.x);
    float3 n = float3(along * side, nz);
    float3 e1 = float3(across, 0.0);
    float3 e2 = float3(-nz * along, side);
    float3 lit = (0.86 + 0.14 * abs(nz)) * lerp(float3(1.0, 1.0, 1.0), light.rgb, 0.4);

    // Where the line of sight here meets the cup, nearest first: its height above the face's plane is `cup` times
    // the square of how far out from the middle it is.
    const float cup = 0.42;
    float s = dot(p, along);
    float u = dot(p, across);
    float A = cup * side * side;
    float B = -(2.0 * cup * nz * s * side + nz);
    float C = cup * (u * u + nz * nz * s * s) - side * s;
    float disc = B * B - 4.0 * A * C;
    float root = sqrt(max(disc, 0.0));
    float2 ts = A > 1e-4 ? float2(-B + root, -B - root) / (2.0 * A) : float2(-C / B, 1e3);
    // Tilted away, a pixel spans more of the cup.
    float spread = 1.2 * px * (0.5 + 0.5 / abs(nz));
    float4 color = float4(0.0, 0.0, 0.0, 0.0);
    [unroll]
    for (int i = 0; i < 2; i++) {
        float2 uv = float2(u, -nz * s + side * (i == 0 ? ts.x : ts.y));
        float3 normal = normalize(-2.0 * cup * uv.x * e1 - 2.0 * cup * uv.y * e2 + n);
        float hit = step(0.0, disc) * step(dot(uv, uv), 1.0);
        color = over(color, blossomAt(uv, normal, seed, spin, nz, alpha, warm, wither, spread) * hit);
    }

    // The stalk runs back from the calyx, bending a little: behind the flower while its face is toward us.
    float2 end = -n.xy * 0.75 + across * 0.08;
    float2 bend = -n.xy * 0.4;
    float stalk = 1e3;
    float2 previous = float2(0.0, 0.0);
    [unroll]
    for (int j = 1; j <= 4; j++) {
        float t = float(j) / 4.0;
        float2 knot = 2.0 * t * (1.0 - t) * bend + t * t * end;
        float2 segment = knot - previous;
        float h = saturate(dot(p - previous, segment) / max(dot(segment, segment), 1e-6));
        stalk = min(stalk, length(p - previous - segment * h));
        previous = knot;
    }
    float stem = smoothstep(0.06 + 1.2 * px, 0.06 - 1.2 * px, stalk) * alpha * smoothstep(0.02, 0.15, length(end));
    float4 stalkColor = float4(lerp(lerp(float3(0.66, 0.24, 0.28), float3(0.5, 0.34, 0.26), wither) * lit, candle, warm * 0.45) * stem, stem);
    return nz > 0.0 ? over(color, stalkColor) : over(stalkColor, color);
}

float leafNoise(float2 x) {
    float2 i = floor(x), f = frac(x);
    float2 u = f * f * (3.0 - 2.0 * f);
    return lerp(lerp(hash(i), hash(i + float2(1.0, 0.0)), u.x), lerp(hash(i + float2(0.0, 1.0)), hash(i + float2(1.0, 1.0)), u.x), u.y);
}

// One side of a leaf at `q` in its own coordinates, tip toward +x, its outline smoothed over `edge`: the blade of a leaf
// cut from a photo, its colour from the photo's, mottled, darker at the edge and along its veins; `facing` below zero
// shows its paler back.
float4 bladeAt(float2 q, float seed, int kind, float facing, float alpha, float edge, float pixel) {
    float4 frame = LEAF_FRAME[kind];
    float2 d = q - float2(frame.x, 0.0);
    float dist = length(d);
    float stalk = 0.03 - max(abs(q.y), max(frame.y - 0.3 - q.x, q.x - frame.x));
    // Past the blade's furthest reach only the stalk can show there: its outline isn't looked up.
    [branch] if (dist > LEAF_EXTENT[kind].x + edge && stalk < -edge) return float4(0.0, 0.0, 0.0, 0.0);
    float reach = leafReach(kind, atan2(d.y, d.x));
    float inside = reach - dist;
    float shape = max(inside, stalk);
    float a = smoothstep(-edge, edge, shape) * alpha;
    [branch] if (a <= 0.0) return float4(0.0, 0.0, 0.0, 0.0);

    float t = saturate(dist / max(reach, 1e-3));
    float3 middle = LEAF_RINGS[kind * 3], halfway = LEAF_RINGS[kind * 3 + 1], rim = LEAF_RINGS[kind * 3 + 2];
    float3 color = t < 0.5 ? lerp(middle, halfway, t * 2.0) : lerp(halfway, rim, t * 2.0 - 1.0);
    color *= 0.86 + 0.26 * frac(seed * 31.7);
    // Mottling and freckles show only where the leaf is drawn big enough to hold them; at the size it shows on the
    // desktop, a pixel or two across a freckle, they only blur it, and aren't worked out at all.
    float detail = smoothstep(0.03, 0.012, pixel);
    [branch] if (detail > 0.0) {
        color *= 1.0 + detail * (0.2 * leafNoise(q * 7.0 + seed * 41.0) - 0.1);
        float2 cell = floor(q * 16.0 + seed * 9.0);
        float freckle = step(0.93, hash(cell + 3.1)) * smoothstep(0.32, 0.12, length(frac(q * 16.0 + seed * 9.0) - 0.5));
        color = lerp(color, color * 0.55, freckle * 0.6 * detail);
    }
    color = lerp(color, color * 0.6, (1.0 - smoothstep(0.0, 0.05, inside)) * 0.45);
    // A darker line a pixel wide all round: the outline reads crisp however small the leaf.
    color = lerp(color, color * 0.84, 1.0 - smoothstep(pixel * 0.6, pixel * 1.6, inside));

    // The veins: the midrib, then those spreading from the base to a palmate leaf's lobes, or branching off a
    // pinnate leaf's midrib toward its edge. Never thinner than a pixel, or they only smudge.
    float width = max(0.012 + 0.012 * (1.0 - t), pixel * 0.8);
    float vein = (1.0 - smoothstep(width * 0.5, width, abs(q.y))) * step(frame.y, q.x) * step(q.x, frame.x + LEAF_EXTENT[kind].y * 0.92);
    [branch] if (frame.z > 0.5) {
        float phase = (d.x - abs(d.y) * 0.85) * 7.0;
        float lateral = 1.0 - smoothstep(0.0, 0.07, abs(frac(phase + 0.5) - 0.5));
        vein = max(vein, lateral * 0.7 * smoothstep(0.02, 0.05, abs(q.y)) * smoothstep(0.0, 0.08, inside));
    } else {
        [loop]
        for (int k = 0; k < 6; k++) {
            float2 dir = LEAF_VEINS[kind * 6 + k];
            if (dir.x == 0.0 && dir.y == 0.0) break;
            float along = dot(d, dir);
            float off = abs(d.x * dir.y - d.y * dir.x);
            float w = max(0.008 + 0.012 * (1.0 - saturate(along / 0.8)), pixel * 0.9);
            vein = max(vein, (1.0 - smoothstep(w * 0.5, w, off)) * step(0.0, along) * smoothstep(0.0, 0.1, inside));
        }
    }
    float3 veined = facing >= 0.0 ? color * 0.72 : color * 1.12;
    color = lerp(color, veined, vein * 0.6);
    // A touch more colour than the photos have, so the leaf holds its own against the wallpaper.
    float grey = dot(color, float3(0.3, 0.59, 0.11));
    color = lerp(float3(grey, grey, grey), color, 1.15);
    // The back is paler and duller.
    if (facing < 0.0) color = lerp(color, float3(0.8, 0.72, 0.56) * dot(color, float3(0.33, 0.33, 0.33)) * 1.6, 0.35);
    return float4(color * a, a);
}

/// A leaf tumbling about its length, curved across like a dry leaf: turned edge on it shows as a bowed sliver, turned
/// further, the inside of the curve, lit where it turns to the light. `px` of it is a pixel.
float4 curledLeafAt(float2 r, float seed, float turn, float flip, float sense, float alpha, float warm, float px) {
    const float curl = 0.22;
    int kind = leafKind(seed);
    float c = flip >= 0.0 ? max(flip, 0.2) : min(flip, -0.2);
    float s = sense * sqrt(saturate(1.0 - c * c));
    float A = curl * s;
    float disc = c * c - 4.0 * A * r.y;
    float root = sqrt(max(disc, 0.0));
    float2 ys = abs(A) > 1e-4 ? float2(c + root, c - root) / (2.0 * A) : float2(r.y / c, 1e3);
    float2 depth = ys * s + curl * ys * ys * c;
    ys = depth.y > depth.x ? ys.yx : ys;
    float4 color = float4(0.0, 0.0, 0.0, 0.0);
    [unroll]
    for (int i = 0; i < 2; i++) {
        float y = i == 0 ? ys.x : ys.y;
        float hit = step(0.0, disc) * step(abs(y), 1.2);
        // The far side of the curve shows only through what the near side leaves uncovered.
        if (hit <= 0.0 || color.a >= 0.999) continue;
        float facing = clamp(c - 2.0 * curl * y * s, -1.0, 1.0);
        float edge = px * (0.6 + 0.6 / max(abs(facing), 0.2));
        float4 piece = bladeAt(float2(r.x, y), seed, kind, facing, alpha, edge, px);
        if (piece.a <= 0.0) continue;
        float across = -2.0 * curl * y * c - s;
        float3 normal = normalize(float3(across * float2(-sin(turn), cos(turn)), c - 2.0 * curl * y * s));
        float lit = dot(normal.z >= 0.0 ? normal : -normal, normalize(float3(-0.35, 0.75, 0.55)));
        piece.rgb *= lerp(0.72, 1.08, saturate(lit));
        // Lit from behind, the thin blade glows in its own colour.
        piece.rgb = lerp(piece.rgb, piece.rgb * 1.35, saturate(-lit) * 0.3);
        piece.rgb *= lerp(float3(1.0, 1.0, 1.0), light.rgb, 0.4);
        piece.rgb = lerp(piece.rgb, candle * piece.a, warm * 0.45);
        color = over(color, piece);
    }
    return color;
}

// A leaf at one moment: its colour, premultiplied. A cherry blossom petal or flower, `petal`, `px` of the leaf to a
// pixel, browns as it withers by `wither`; a flower's face points `direction` on the screen, and a petal curves the way
// it tumbles, `sense`.
float4 leafAt(float2 p, float seed, float turn, float flip, float alpha, float warm, float wither, float direction, float sense, float px,
              float petal) {
    [branch] if (petal > 0.5 && frac(seed * 23.3) < 0.035) {
        return flowerAt(p * 2.0, seed, turn, flip, direction, alpha, warm, wither, px * 2.0);
    }
    float2 r = float2(cos(turn) * p.x + sin(turn) * p.y, -sin(turn) * p.x + cos(turn) * p.y) * 2.0;
    // A pixel in `r`, as the Mac and Linux take it from fwidth, which can't be had in the loop drawing the exposure.
    float pixel = max(2.0 * px * (abs(cos(turn)) + abs(sin(turn))), 1e-4);
    [branch] if (petal > 0.5) {
        return curledPetalAt(r, seed, turn, flip, sense, alpha, warm, wither, pixel);
    }
    return curledLeafAt(r, seed, turn, flip, sense, alpha, warm, pixel);
}

float flicker(float seed) {
    return 0.86 + 0.08 * sin(time * 11.0 + seed * 2.1) + 0.06 * sin(time * 29.0 + 1.3 + seed * 4.3);
}

// How much candlelight reaches a point: the cursor's, and the pumpkins' in the snow.
float candlelight(float2 at) {
    float2 d = at - lantern.xy;
    float glow = lantern.w * flicker(0.0) * exp(-dot(d, d) / (lantern.z * lantern.z));
    for (int k = 0; k < 3; k++) {
        float4 pumpkin = pumpkins[k];
        if (pumpkin.w <= 0.0) continue;
        float2 e = at - pumpkin.xy;
        glow += pumpkin.w * flicker(float(k + 1)) * exp(-dot(e, e) / (pumpkin.z * pumpkin.z));
    }
    return min(glow, 1.0);
}

struct SpriteIn {
    float2 position : POSITION;
    float2 velocity : VELOCITY;
    // Size, alpha, softness and tint amount in one input: vs_4_0 takes at most 16, SV_VertexID among them.
    float4 body : BODY;
    float3 tintColor : TINTCOLOR;
    float lump : LUMP;
    float4 ghost : GHOST;
    float4 pose : POSE;
    float2 mood : MOOD;
    float3 leaf : LEAF;
    float2 spin : SPIN;
    float2 rain : RAIN;
    float4 drop : DROP;
    float petal : PETAL;
    uint vid : SV_VertexID;
};

struct SpriteOut {
    float4 position : SV_Position;
    float2 coord : TEXCOORD0;
    float alpha : ALPHA;
    float soft : SOFT;
    float4 tint : TINT;
    float2 streak : STREAK;
    float radius : RADIUS;
    float lump : LUMP;
    float spin : SPIN;
    float warm : WARM;
    // A ghost's seed, the drift's surface in its own sizes from its middle, how far its eyes are open and how far it
    // has taken shape; its paws as the sprite has them; its dab and anger, then its size in points.
    nointerpolation float4 ghost : GHOST;
    nointerpolation float4 pose : POSE;
    nointerpolation float4 mood : MOOD;
    // A leaf's seed, which way it points and how much of its face shows, then how many moments of the exposure it is
    // drawn at; how much wider the sprite is than the leaf, and how far the leaf turns and tumbles over the exposure;
    // one for a cherry blossom petal or flower.
    nointerpolation float4 leaf : LEAF;
    nointerpolation float4 smear : SMEAR;
    nointerpolation float petal : PETAL;
    // Rain: a raindrop's streak or a droplet it throws up (one), a drop running down the glass or a bead (two), one
    // hanging under an edge (three), spray on the glass (four) or a piece of a running drop's film (five); how far
    // along a hanging one is; the sprite's size and its quad's, in pixels.
    nointerpolation float4 rain : RAIN;
    // A drop on the glass: its outline's seed, how it has turned as it ran, how far it bulges forward, held back, and
    // how far it is squashed or stretched.
    nointerpolation float4 drop : DROPSHAPE;
};

// A drop hanging under an edge, in radii of the drop, from where it clings. Up to one along, it fills: a small one is
// a flat cap under the edge, and the more water it holds the further it sags, its sides straightening, its foot
// round. Where it meets the edge it flares out into it, as water wetting the edge does. From one to two it lets go,
// stretching down for an instant before it falls. Its width and height radii, and how far below the edge its middle is.
float3 hangingShape(float along) {
    float fill = saturate(along), pull = saturate(along - 1.0);
    float2 axes = float2(lerp(1.2, 0.9, fill) * (1.0 - 0.15 * pull), lerp(0.6, 1.25, fill) * (1.0 + 0.5 * pull));
    return float3(axes, -axes.y * lerp(0.15, 0.8, fill) - 0.3 * pull);
}

// How far it flares out into the edge.
float hangingFlare(float along) {
    return lerp(0.8, 0.6, saturate(along));
}

// How far above and below where it clings it reaches.
float2 hangingReach(float along) {
    float3 shape = hangingShape(along);
    return float2(0.05, shape.z - shape.y);
}

// A raindrop in the air shows as the whole streak it draws over a 1/35 s exposure, the sprite at its head; a drop on
// the glass draws out a tail behind it as it runs, and smears back along its path over a 1/40 s exposure, as a leaf
// does, so a fast one glides instead of hopping; one hanging under an edge clings at its position.
SpriteOut rainVertex(SpriteIn s, float2 corner) {
    [branch] if (s.rain.x > 4.5) {
        // A piece of the film a running drop leaves behind: `velocity` from one end to the other, `size` wide.
        float thick = max(s.body.x * scale, 1.0);
        float2 piece = s.velocity * scale;
        float span = length(piece) + thick + 2.0;
        SpriteOut f = (SpriteOut)0;
        float2 at = (s.position + shake.xy) / viewSize * 2.0 - 1.0;
        f.position = float4(at + (corner - 0.5) * span * 2.0 / (viewSize * scale), 0.0, 1.0);
        f.coord = float2(corner.x, 1.0 - corner.y);
        f.streak = piece / span;
        f.radius = thick / span * 0.5;
        f.alpha = s.body.y;
        f.rain = float4(s.rain.x, 0.0, thick, span);
        return f;
    }
    float pixels = max(s.body.x * scale, 1.5);
    bool glass = s.rain.x > 1.5;
    float speed = length(s.velocity);
    float tail = min(speed * 0.08, s.body.x * 0.9);
    float smear = speed * 0.024;
    float2 travel = s.velocity * 0.028;
    if (glass) {
        travel = speed > 0.0 ? -s.velocity / speed * (tail + smear) : float2(0.0, 0.0);
    }
    float2 streak = travel * scale;
    // A running drop or a bead reaches past its outline into the field the glass is drawn from.
    float reach = s.rain.x > 1.5 && s.rain.x < 2.5 ? 2.2 : glass ? 1.4 : 1.0;
    float extent = max(pixels * reach + length(streak) + (glass ? 2.0 : 0.0), 2.0);
    float2 middle = s.position - (glass ? -travel : travel) * 0.5;
    if (s.rain.x > 2.5 && s.rain.x < 3.5) {
        float2 reach = hangingReach(s.rain.y) * pixels * 0.5;
        float3 shape = hangingShape(s.rain.y);
        extent = max(reach.x - reach.y, 2.0 * (shape.x + 1.5 * hangingFlare(s.rain.y)) * pixels * 0.5) + 4.0;
        middle = s.position + float2(0.0, (reach.x + reach.y) * 0.5) / scale;
        streak = float2(0.0, 0.0);
    }
    float2 offset = (corner - 0.5) * extent;
    // A raindrop in the air is a thin line: its quad lies along it rather than squaring it.
    [branch] if (s.rain.x < 1.5 && length(streak) > 0.0) {
        float2 axis = normalize(streak);
        float wide = pixels * 1.2 + 2.0;
        offset = (corner.x - 0.5) * (length(streak) + wide) * axis + (corner.y - 0.5) * wide * float2(-axis.y, axis.x);
    }
    SpriteOut o = (SpriteOut)0;
    float2 center = (middle + shake.xy) / viewSize * 2.0 - 1.0;
    o.position = float4(center + offset * 2.0 / (viewSize * scale), 0.0, 1.0);
    o.coord = float2(0.5 + offset.x / extent, 0.5 - offset.y / extent);
    o.streak = streak / extent;
    o.radius = pixels / extent * 0.5;
    o.alpha = s.body.y * min(pixels / 1.5, 1.0);
    o.soft = s.body.z;
    // For a running drop, in place of how far along a hanging one is: the share of it from its head back that is its
    // smear.
    float blur = s.rain.x < 2.5 && tail + smear > 0.0 ? smear / (tail + smear) : s.rain.y;
    o.rain = float4(s.rain.x, glass ? blur : s.rain.y, pixels, extent);
    o.drop = s.drop;
    return o;
}

// The lens shading of a drop: dark toward its rim, a bright crescent along its foot, a glint near its top.
float4 lensColor(float darkA, float lightA, float inside, float alpha) {
    float3 dark = float3(0.03, 0.04, 0.06);
    float3 bright = float3(0.93, 0.96, 1.0) * light.rgb;
    float a = (darkA + lightA - darkA * lightA) * inside * alpha;
    return float4((dark * darkA * (1.0 - lightA) + bright * lightA) * inside * alpha, a);
}

// A drop in the air works as a ball lens: what is above it, the lit window it hangs from, shows upside down in its
// lower part, and what is below, darker, in its upper part; the light catches its outline only where it curves away
// underneath, and glints near its top.
float4 hangingAt(SpriteOut i, float2 p) {
    float radius = i.radius;
    float along = i.rain.y;
    float3 shape = hangingShape(along);
    float2 reach = hangingReach(along);
    float2 q = p / radius + float2(0.0, (reach.x + reach.y) * 0.5);
    float2 e = (q - float2(0.0, shape.z)) / shape.xy;
    float squareness = lerp(2.0, 2.6, saturate(along));
    float head = (pow(pow(abs(e.x), squareness) + pow(abs(e.y), squareness), 1.0 / squareness) - 1.0) * min(shape.x, shape.y);
    // The edge itself, everything above where it clings: the drop runs into it in a smooth hollow curve, and nothing
    // of it shows above.
    float k = hangingFlare(along);
    float above = 0.05 - q.y;
    float h = saturate(0.5 + 0.5 * (above - head) / k);
    float flared = lerp(above, head, h) - k * h * (1.0 - h);
    float body = max(flared, q.y - 0.05) + 1.0;
    // Smoothed over a pixel, worked out from the drop's size: no gradients in a branch.
    float aa = 1.2 / max(radius * i.rain.w, 0.5);
    float inside = 1.0 - smoothstep(1.0 - aa, 1.0, body);
    if (inside < 0.002) return float4(0.0, 0.0, 0.0, 0.0);
    float rim = smoothstep(0.45, 1.0, body);
    float tiny = 1.0 - smoothstep(3.0, 9.0, i.rain.z);
    float darkA = 0.07 + 0.38 * rim * (0.55 + 0.45 * saturate(-e.y)) + 0.22 * tiny;
    float crescent = (1.0 - smoothstep(0.55, 0.92, length(e))) * smoothstep(-0.05, -0.7, e.y) * smoothstep(0.75, 0.2, abs(e.x)) * 0.5;
    float2 g = e - float2(-0.3, 0.38);
    float glint = exp(-dot(g, g) / 0.035) * 0.95;
    float sheen = smoothstep(0.7, 0.97, body) * 0.22 * lerp(0.3, 1.0, smoothstep(0.2, -0.6, e.y));
    return lensColor(darkA, saturate(crescent + glint + sheen), inside, i.alpha);
}

// How far a drop's outline reaches, at the angle whose cosine and sine from the way it runs are `c` and `s`: never
// quite round, its edge held to the glass in places, bulging forward while it is held back, and squashed or stretched
// for a moment after a jolt.
float outline(SpriteOut i, float c, float s) {
    if (i.drop.x == 0.0) return 1.0;
    float a = atan2(s, c);
    float seed = i.drop.x * 6.2832;
    float wobble = 0.07 * cos(2.0 * a + seed * 3.0 + i.drop.y) + 0.045 * cos(3.0 * a + seed * 7.0 - i.drop.y * 1.3);
    return 1.0 + wobble + i.drop.z * max(c, 0.0) * max(c, 0.0) + i.drop.w * cos(2.0 * a);
}

float smoothUnion(float a, float b, float k) {
    float h = saturate(0.5 + 0.5 * (b - a) / k);
    return lerp(b, a, h) - k * h * (1.0 - h);
}

// How far out a drop on the glass `p` is, from its middle at zero to its outline at one: its head, round but for its
// outline's quirks, and the tail it draws out behind it as it runs, `run` long along `axis`.
float dropDistance(SpriteOut i, float2 p, float2 head, float2 axis, float run) {
    float along = run > 0.001 ? clamp(dot(p - head, axis) / run, 0.0, 1.0) : 0.0;
    float width = i.radius * lerp(1.0, 0.3, along);
    float2 r = (p - head) / max(i.radius, 0.001);
    float reach = length(r);
    float c = reach > 0.0 ? dot(r, -axis) / reach : 1.0;
    float s = reach > 0.0 ? (r.x * axis.y - r.y * axis.x) / reach : 0.0;
    float body = reach / outline(i, c, s);
    return along > 0.0 ? smoothUnion(body, length(p - head - axis * along * run) / max(width, 0.001), 0.2) : body;
}

// A drop on the glass works as a little lens: darker toward its rim, most of all along its foot, where it bends the
// light from above into a bright crescent, and a glint near its top. Its head leads, at `head`; the tail it draws out
// behind it as it runs, `run` long along `axis`, narrows away.
float4 glassDropAt(SpriteOut i, float2 p, float2 head, float2 axis, float run) {
    float along = run > 0.001 ? clamp(dot(p - head, axis) / run, 0.0, 1.0) : 0.0;
    float width = i.radius * lerp(1.0, 0.3, along);
    float d = dropDistance(i, p, head, axis, run);
    float aa = 1.2 / max(width * i.rain.w, 0.5);
    float inside = 1.0 - smoothstep(1.0 - aa, 1.0, d);
    if (inside < 0.002) return float4(0.0, 0.0, 0.0, 0.0);
    float2 q = (p - head) / max(i.radius, 0.001);
    float rim = smoothstep(0.45, 1.0, d);
    // A bead only a few pixels across shows mostly as its dark rim and its glint; drawn as faint as a big drop, a
    // trail of them would vanish.
    float tiny = 1.0 - smoothstep(3.0, 9.0, i.rain.z);
    // Spray is finer still: its glint shows on a dark window, its rim hardly on a light one.
    float rimmed = i.rain.x > 3.5 ? 0.4 : 1.0;
    float darkA = (0.07 + 0.38 * rim * (0.55 + 0.45 * saturate(-q.y)) + 0.22 * tiny) * (1.0 - along * 0.5) * rimmed;
    float crescent = (1.0 - smoothstep(0.55, 0.92, d)) * smoothstep(-0.05, -0.7, q.y) * smoothstep(0.75, 0.2, abs(q.x)) * 0.5;
    float2 g = q - float2(-0.3, 0.38);
    float glint = exp(-dot(g, g) / 0.035) * 0.95;
    return lensColor(darkA, saturate(crescent * (1.0 - along) + glint), inside, i.alpha);
}

// The film of water a running drop leaves on the glass: all but clear, but for its edges, where it bends the light,
// and a sheen along the side the light comes from. A piece ends square, so where one meets the next nothing doubles.
float4 filmAt(SpriteOut i, float2 p) {
    float2 half_ = i.streak * 0.5;
    float reach = length(half_);
    float2 axis = reach > 0.0 ? half_ / reach : float2(0.0, -1.0);
    if (abs(dot(p, axis)) > reach) return float4(0.0, 0.0, 0.0, 0.0);
    float side = dot(p, float2(-axis.y, axis.x)) / max(i.radius, 0.001);
    float d = abs(side);
    float aa = 1.2 / max(i.rain.z * 0.5, 0.5);
    float inside = 1.0 - smoothstep(1.0 - aa, 1.0, d);
    if (inside < 0.002) return float4(0.0, 0.0, 0.0, 0.0);
    float darkA = 0.04 + 0.16 * smoothstep(0.5, 1.0, d);
    float sheen = 0.22 * exp(-(side + 0.6) * (side + 0.6) / 0.05);
    return lensColor(darkA, saturate(0.06 * (1.0 - d * d) + sheen), inside, i.alpha);
}

float4 rainAt(SpriteOut i, float2 p) {
    [branch] if (i.rain.x > 4.5) {
        return filmAt(i, p);
    }
    [branch] if (i.rain.x > 2.5 && i.rain.x < 3.5) {
        return hangingAt(i, p);
    }
    float2 half_ = i.streak * 0.5;
    float span = dot(half_, half_);
    [branch] if (i.rain.x < 1.5) {
        // Water in the air shows what is brightest around it: a bright thread against a dark backdrop, a darker one
        // against a light one. Not knowing which is behind it, a raindrop is drawn as both, a bright core in a grey
        // sheath, faint and brightest at its head. Its sheath reaches a little past the square the Mac draws it in,
        // which cuts it off there.
        if (max(abs(p.x), abs(p.y)) > 0.5) return float4(0.0, 0.0, 0.0, 0.0);
        float t = span > 0.0 ? clamp(dot(p, half_) / span, -1.0, 1.0) : 0.0;
        float r = length(p - half_ * t) / max(i.radius, 0.001);
        float head = span > 0.0 ? 0.25 + 0.75 * pow(t * 0.5 + 0.5, 2.0) : 1.0;
        float strength = i.alpha * head;
        float sheath = (1.0 - smoothstep(lerp(0.5, 0.0, i.soft), 1.15, r)) * strength;
        float core = (1.0 - smoothstep(0.0, 0.7, r)) * strength;
        float a = sheath + core - sheath * core;
        if (a < 0.002) return float4(0.0, 0.0, 0.0, 0.0);
        return float4(float3(0.22, 0.26, 0.32) * sheath * (1.0 - core) + float3(0.86, 0.9, 0.97) * light.rgb * core, a);
    }
    // A running drop or a bead is drawn with the glass, from the field.
    [branch] if (i.rain.x < 2.5) {
        return float4(0.0, 0.0, 0.0, 0.0);
    }
    // The drop at every moment of the exposure, from where it is back to where it was, each with its tail, close
    // enough together that its glint draws a line rather than a row of dots.
    float2 axis = span > 0.0 ? half_ / sqrt(span) : float2(0.0, 1.0);
    float total = 2.0 * sqrt(span);
    float smear = total * i.rain.y;
    int moments = clamp(int(ceil(smear * i.rain.w / 0.75)), 1, 16);
    float4 sum = float4(0.0, 0.0, 0.0, 0.0);
    [loop]
    for (int k = 0; k < moments; k++) {
        float back = moments > 1 ? float(k) / float(moments - 1) : 0.0;
        sum += glassDropAt(i, p, -half_ + axis * smear * back, axis, total - smear);
    }
    return sum / float(moments);
}

// A leaf's sprite, this corner of it. About a 1/40 s exposure: at 30 frames a second a falling leaf smears most of the
// way to where the next frame shows it, so it glides instead of hopping. The sprite sits midway along the smear.
SpriteOut leafVertex(SpriteIn s, float2 corner) {
    float exposure = 0.024;
    float pixels = max(s.body.x * scale, 2.0);
    float2 travel = s.velocity * exposure;
    float extent = pixels + length(travel) * scale;
    float2 middle = (s.position - travel * 0.5 + shake.xy) / viewSize * 2.0 - 1.0;
    SpriteOut o = (SpriteOut)0;
    o.position = float4(middle + (corner - 0.5) * extent * 2.0 / (viewSize * scale), 0.0, 1.0);
    o.coord = float2(corner.x, 1.0 - corner.y);
    o.streak = travel / max(s.body.x, 0.001);
    float turnSmear = s.spin.x * exposure;
    float flipSmear = s.spin.y * exposure;
    // Enough moments along the smear that no copy of the leaf stands apart from the next.
    float motion = length(travel) * scale + (abs(turnSmear) + abs(flipSmear)) * pixels * 0.5;
    o.leaf = float4(s.leaf, clamp(ceil(motion / 1.2), 1.0, 8.0));
    // The last is a pixel, in the leaf's own size.
    o.smear = float4(extent / pixels, turnSmear, flipSmear, 1.0 / pixels);
    o.alpha = s.body.y;
    o.warm = candlelight(s.position);
    o.tint = float4(0.0, 0.0, 0.0, s.body.w);
    o.pose = s.pose;
    o.petal = s.petal;
    return o;
}

// A sprite left out of a pass: every corner on one point, outside the screen, so no pixel of it is drawn.
SpriteOut culled() {
    SpriteOut o = (SpriteOut)0;
    o.position = float4(2.0, 2.0, 0.0, 1.0);
    return o;
}

SpriteOut spriteVertex(SpriteIn s) {
    float2 corner = float2(float(s.vid & 1), float(s.vid >> 1));
    [branch] if (s.leaf.x != 0.0) {
        return leafVertex(s, corner);
    }
    [branch] if (s.rain.x > 0.0) {
        // A running drop or a bead is drawn with the glass, from the field.
        [branch] if (s.rain.x > 1.5 && s.rain.x < 2.5) {
            return culled();
        }
        return rainVertex(s, corner);
    }
    float pixels = s.body.x * scale;
    // About a 1/55 s exposure, capped so even the fastest grain stays a short smear and never reads as rain.
    float2 travel = s.velocity * 0.018;
    float smear = min(length(travel), s.body.x * (s.lump > 0.0 ? 1.2 : 2.2));
    float2 streak = smear > 0.25 ? normalize(travel) * smear * scale : float2(0.0, 0.0);
    // A lump's ragged edge reaches past its nominal size.
    float reach = s.lump > 0.0 ? 1.3 : 1.0;
    float extent = max(pixels * reach + length(streak), 2.0);
    SpriteOut o;
    float2 center = (s.position + shake.xy) / viewSize * 2.0 - 1.0;
    o.position = float4(center + (corner - 0.5) * extent * 2.0 / (viewSize * scale), 0.0, 1.0);
    o.coord = float2(corner.x, 1.0 - corner.y);
    o.streak = streak / extent;
    o.radius = pixels / extent * 0.5;
    // A streak spreads the same flake over more pixels, so each is fainter.
    o.alpha = s.body.y * min(pixels / 2.0, 1.0) * pixels / max(pixels + length(streak) * 0.6, 0.001);
    o.soft = s.body.z;
    o.tint = float4(s.tintColor, s.body.w);
    o.lump = s.lump;
    o.spin = s.lump > 0.0 ? time * (s.lump - 0.5) * 9.0 + s.lump * 40.0 : 0.0;
    o.warm = candlelight(s.position);
    o.ghost = s.ghost;
    o.pose = s.pose;
    o.mood = float4(s.mood, s.body.x, 0.0);
    o.leaf = float4(0.0, 0.0, 0.0, 0.0);
    o.smear = float4(0.0, 0.0, 0.0, 0.0);
    o.rain = float4(0.0, 0.0, 0.0, 0.0);
    o.petal = 0.0;
    if (s.ghost.x > 0.0) {
        o.spin = time + s.ghost.x * 40.0;
        o.ghost.y = (s.ghost.y - s.position.y) / max(s.body.x, 0.001);
    }
    return o;
}

// How far inside a ghost a point is, in its own sizes. Snow from the drift heaps up and takes the ghost's shape: a sheet
// over a tall round head that flares into swaying folds and runs into the drift through a skirt of snow. Gives back the
// point moved with its swaying body, how far the sheet reaches out at that height and how much a paw covers its face.
float ghostShape(float2 p, float t, float4 ghost, float4 pose, float2 mood, out float2 q, out float side, out float cover) {
    float ground = ghost.y;
    float paws = pose.x, hold = pose.y, armAngle = pose.z, wave = pose.w;
    float dab = mood.x, anger = mood.y;
    float heap = 0.3 * smoothstep(0.0, 0.5, ghost.w);
    float shaped = smoothstep(0.4, 1.0, ghost.w);
    // A wave passing through its middle bobs it up and down; a dab ducks it a little.
    q = float2(p.x - sin(t * 1.2 + p.y * 3.5) * 0.02 * (0.22 - p.y) * shaped, p.y - wave * 0.025 * sin(t * 6.0));
    q += dab * float2(0.015, 0.02);
    // A cross one shakes with rage, and throws its whole body into a throw: back as it winds up, forward as it lets go.
    q.x += anger * shaped * 0.01 * sin(t * 57.0);
    float lean = anger * hold * clamp((armAngle - 0.5) / 1.25, -0.6, 1.0);
    q.x += lean * 0.14 * max(q.y - ground, 0.0);
    side = 0.17 + pow(max(0.22 - q.y, 0.0), 1.3) * 0.35;
    float sheet = q.y > 0.22 ? 0.17 - length(q - float2(0.0, 0.22)) : side - abs(q.x);
    float skirt = ground + 0.07 * smoothstep(0.45, 0.0, abs(p.x)) - p.y;
    float meld = max(0.05 - abs(sheet - skirt), 0.0) / 0.05;
    float formed = max(sheet, skirt) + meld * meld * 0.05 * 0.25;
    // Paws hang tucked into its sides until it throws them up to say boo, holds one out for a sign or a throw,
    // spreads both for a wave that runs in at one paw, through its shoulders and out at the other, or dabs:
    // one paw flung up and out, the other bent across its face.
    cover = 0.0;
    for (int h = 0; h < 2; h++) {
        float hand = float(h) * 2.0 - 1.0;
        float up = max(max(paws, wave), dab);
        float angle = lerp(-1.35, 0.6 + 0.12 * sin(t * 9.0 + hand), paws);
        if (h == 1) {
            angle = lerp(angle, armAngle, hold);
            up = max(up, hold);
        }
        float2 joint = float2(hand * 0.17, 0.1);
        for (int k = 1; k <= 3; k++) {
            float2 straight = float2(hand * 0.17, 0.1) + float2(hand * cos(angle), sin(angle)) * (0.057 * float(k));
            float x = hand * (0.17 + 0.07 * float(k));
            float2 next = lerp(straight, float2(x, 0.12 + 0.045 * sin(t * 6.0 - x * 12.0)), wave);
            float2 bent = k == 1 ? float2(-0.1, 0.17) : (k == 2 ? float2(-0.02, 0.24) : float2(0.07, 0.3));
            float2 dabbed = h == 1 ? float2(0.17, 0.1) + float2(cos(0.75), sin(0.75)) * (0.06 * float(k)) : bent;
            next = lerp(next, dabbed, dab);
            float2 bone = next - joint;
            float along = saturate(dot(q - joint, bone) / max(dot(bone, bone), 1e-5));
            float radius = 0.045 * (0.4 + 0.6 * up) * (1.0 - 0.08 * float(k - 1) - 0.08 * along);
            float paw = radius - length(q - joint - bone * along);
            if (h == 0) {
                cover = max(cover, smoothstep(-0.005, 0.005, paw) * dab);
            }
            float join = max(0.03 - abs(formed - paw), 0.0) / 0.03;
            formed = max(formed, paw) + join * join * 0.03 * 0.25;
            joint = next;
        }
    }
    return lerp(ground + heap * smoothstep(0.34, 0.0, abs(p.x)) - p.y, formed, shaped);
}

// A ghost's colour where `ghostShape` put this pixel `inside` it, `slope` being how that changes across the screen.
float4 ghostColor(SpriteOut i, float2 p, float2 q, float side, float cover, float inside, float2 slope) {
    float t = i.spin;
    float ground = i.ghost.y;
    float shaped = smoothstep(0.4, 1.0, i.ghost.w);
    float anger = i.mood.y;
    // Its middle reaches down into the drift, hiding the drift's bright edge where the two meet, and fades out
    // lower down and to the sides.
    float under = ground - p.y;
    float sunk = (1.0 - smoothstep(0.05, 0.11, under)) * smoothstep(0.45, 0.25, abs(p.x));
    float a = smoothstep(0.0, 0.02, inside) * max(1.0 - smoothstep(-0.015, 0.0, under), sunk);
    if (a < 0.002) discard;

    // Lit as the drifts are: bright at its surface, shaded deeper in and on the sides turned from the light.
    float depth = max(inside, 0.0) * i.mood.z;
    float lit = length(slope) > 0.0 ? dot(normalize(-slope), normalize(float2(-0.5, 1.0))) : 1.0;
    float folds = (0.5 + 0.5 * sin(q.x / side * 7.5 + sin(q.y * 5.0 + t * 0.9) * 0.8)) * smoothstep(0.18, -0.2, q.y) * shaped;
    float shade = (1.0 - exp(-depth / 30.0)) * 0.32 + (1.0 - lit) * 0.6 * exp(-depth / 5.0) + folds * 0.18;
    float3 shadow = lerp(float3(0.72, 0.78, 0.88), shadowTint.rgb, shadowTint.a);
    float3 surface = lerp(float3(0.925, 0.94, 0.965), min(shadowTint.rgb * 1.18, float3(1.0, 1.0, 1.0)), shadowTint.a * 0.2);
    float3 color = lerp(surface, shadow, saturate(shade));
    color = lerp(color, float3(0.975, 0.982, 0.995), exp(-depth * 0.9) * 0.6);
    // Down in the drift it takes on the drift's own colour at that depth, so no seam shows where it fades.
    float below = max(under, 0.0) * i.mood.z;
    float3 drift = lerp(surface, shadow, saturate((1.0 - exp(-below / 30.0)) * 0.32 + 0.064 * exp(-below / 5.0)));
    color = lerp(color, lerp(drift, float3(0.975, 0.982, 0.995), exp(-below * 0.9) * 0.6), smoothstep(1.0, 4.0, below));
    [branch] if (autumn > 0.5) {
        float2 world = float2(i.position.x / scale, viewSize.y - i.position.y / scale);
        color = litter(world) * (1.0 - saturate(shade) * 0.6);
    }
    color += (hash(floor(i.position.xy)) - 0.5) * 0.02;
    float glint = autumn > 0.5 ? 0.0 : hash(floor(i.position.xy * 0.5) + 31.7);
    if (glint > 0.992) {
        float twinkle = pow(saturate(sin(time * (0.6 + glint * 1.8) + glint * 90.0)), 28.0);
        color = lerp(color, float3(1.0, 1.0, 1.0), twinkle * exp(-depth / 7.0));
    }
    color *= autumn > 0.5 ? lerp(float3(1.0, 1.0, 1.0), light.rgb, 0.4) : light.rgb;
    color = lerp(color, rim.rgb, rim.a * exp(-depth / 2.5) * (1.0 - autumn));
    color = lerp(color, candle, i.warm * (0.35 + 0.65 * exp(-depth / 14.0)) * 0.55);

    // Two dark hollows for eyes, blinking now and then; a cross one glares under brows slanting down inward, embers
    // glowing in its eyes, and scowls with its teeth bared.
    float blink = step(frac(t * 0.29 + i.ghost.x * 7.0), 0.035) * (1.0 - anger);
    float2 eye = float2(0.03, 0.042 * (1.0 - 0.85 * blink));
    float eyes = 0.0;
    float embers = 0.0;
    for (int n = 0; n < 2; n++) {
        float s = float(n) * 2.0 - 1.0;
        float2 e = q - float2(s * 0.065, 0.24);
        float glare = lerp(1.0, smoothstep(0.004, -0.004, e.y - (0.006 + 0.7 * s * e.x)), anger);
        eyes = max(eyes, (1.0 - smoothstep(0.75, 1.0, length(e / eye))) * glare);
        float2 from = float2(s * 0.02, 0.266);
        float2 brow = float2(s * 0.105, 0.302) - from;
        float along = saturate(dot(q - from, brow) / dot(brow, brow));
        eyes = max(eyes, (1.0 - smoothstep(0.008, 0.013, length(q - from - brow * along))) * anger);
        embers = max(embers, 1.0 - smoothstep(0.008, 0.016, length(q - float2(s * 0.062, 0.232))));
    }
    float2 m = q - float2(0.0, 0.152);
    float scowl = (1.0 - smoothstep(0.0, 0.006, max(abs(m.x) - 0.05, abs(m.y) - 0.016 - 0.006 * cos(m.x * 20.0)))) * anger;
    float teeth = step(0.016 - 0.016 * abs(frac(m.x * 25.0) * 2.0 - 1.0), m.y + 0.004)
        + step(m.y - 0.004, -0.016 + 0.016 * abs(frac(m.x * 25.0 + 0.5) * 2.0 - 1.0));
    eyes = max(eyes, scowl * (1.0 - saturate(teeth)));
    eyes *= i.ghost.z * (1.0 - cover);
    embers *= anger * i.ghost.z;
    float paws = i.pose.x;
    float mouth = paws > 0.05 ? 1.0 - smoothstep(0.75, 1.0, length((q - float2(0.0, 0.135)) / (float2(0.026, 0.036) * max(paws, 0.05)))) : 0.0;
    color = lerp(color, float3(0.06, 0.06, 0.09), max(eyes, mouth * i.ghost.z));
    color = lerp(color, float3(1.0, 0.38, 0.1) * (0.85 + 0.15 * sin(t * 13.0)), embers);
    return float4(color * a, a);
}

// The leaf over the exposure, from where it was to where it is now, turning and tumbling on the way.
float4 leafSmear(SpriteOut i, float2 p) {
    int n = int(i.leaf.w);
    float4 sum = float4(0.0, 0.0, 0.0, 0.0);
    [loop]
    for (int k = 0; k < n; k++) {
        float along = (float(k) + 0.5) / float(n) - 0.5;
        float back = along - 0.5;
        sum += leafAt(p * i.smear.x - i.streak * along, i.leaf.x, i.leaf.y + i.smear.y * back,
                      clamp(i.leaf.z + i.smear.z * back, -1.0, 1.0), i.alpha, i.warm, i.tint.a, i.pose.y,
                      i.smear.z > 0.0 ? -1.0 : 1.0, i.smear.w, i.petal);
    }
    sum /= float(n);
    if (sum.a < 0.002) discard;
    return sum;
}

// Smooth polynomial minimum for organic melting/mixing
float smin_poly(float a, float b, float k) {
    float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return lerp(b, a, h) - k * h * (1.0 - h);
}

// Smooth polynomial maximum for rounded intersection
float smax_poly(float a, float b, float k) {
    float h = clamp(0.5 + 0.5 * (a - b) / k, 0.0, 1.0);
    return lerp(b, a, h) + k * h * (1.0 - h);
}

// 3D Snowman Shader: 2-ball proportions with organically mixed neck,
// flattened bottom 25% resting solidly on window docks/taskbar,
// granular snow roughness texture (no plastic round circles),
// wooden twig stick arms, carrot nose, coal eyes with glints, curved smile, coal buttons, and neat randomized scarf collar (no pink blush).
float4 snowmanColor(SpriteOut i, float2 p) {
    float facing = i.ghost.y < 0.0 ? -1.0 : 1.0;
    float wobble = i.ghost.z; // 0.0 to 1.0
    float seed = i.ghost.w; // Scarf color index (0 to 5)
    float armAngle = i.pose.x;
    float twigStyle = i.pose.y; // 0 = Twigs, 1 = Broomstick, 2 = Waving
    float breath = i.pose.z;
    float hatStyle = i.pose.w; // 0 = Top Hat, 1 = Beanie, 2 = Bucket, 3 = Bare

    // Dynamic snowball radii passed in mood (normalized to quad size)
    float R_base = max(i.mood.x, 0.04);
    float R_head = max(i.mood.y, 0.03);

    // Apply gentle breath animation
    p.x -= wobble * 0.010 * sin(p.y * 14.0 + i.spin * 5.0);
    p.y -= breath * 0.004;

    float on_window = i.lump;
    // Base sphere: semicircular/half-cut on windows, nestled into snowpile on ground
    float flat_bottom = -0.320;
    float2 C_base = (on_window > 0.5)
        ? float2(0.0, flat_bottom)
        : float2(0.0, flat_bottom + 0.5 * R_base);
    // Head sphere resting dynamically atop base sphere with organic neck overlap
    float2 C_head = (on_window > 0.5)
        ? float2(0.0, flat_bottom + 1.0 * R_base + 0.78 * R_head)
        : float2(0.0, flat_bottom + 1.5 * R_base + 0.78 * R_head);

    // Distances to spheres with organic hand-rolled snow undulations (breaks perfect circularity)
    float2 p_b = p - C_base;
    float dist_b = length(p_b);
    float lump_b = (sin(p_b.x * 24.0 + p_b.y * 18.0) * 0.0035 + cos(p_b.x * 40.0 - p_b.y * 30.0) * 0.0020) * (R_base / 0.22);
    float d_base = dist_b - R_base + lump_b;

    float2 p_h = p - C_head;
    float dist_h = length(p_h);
    float lump_h = (sin(p_h.x * 28.0 + p_h.y * 22.0) * 0.0030 + cos(p_h.x * 44.0 - p_h.y * 34.0) * 0.0016) * (R_head / 0.15);
    float d_head = dist_h - R_head + lump_h;

    // Organically mix the lower and upper snowballs at the neck seam
    float d_snow = smin_poly(d_base, d_head, 0.030 * ((R_base + R_head) / 0.38));
    float a_snow = 1.0 - smoothstep(0.0, 0.0035, d_snow);

    // --- Arms & Hands (Twig branches, Broomstick, Waving, Candy Cane, or Pine Branch) ---
    float d_arms = 1.0;
    float d_broom_straw = 1.0;
    float arm_len = R_base * 1.02;

    if (twigStyle >= 3.5) {
        // Style 4: Pine Branch (woody twig with evergreen needle clusters)
        float2 arm_base_r = C_base + float2(R_base * 0.82 * facing, R_base * 0.44);
        float2 arm_dir_r = normalize(float2(facing * cos(armAngle), sin(armAngle)));
        float2 to_pr = p - arm_base_r;
        float arm_tr = clamp(dot(to_pr, arm_dir_r) / arm_len, 0.0, 1.0);
        float d_arm_r = length(to_pr - arm_dir_r * (arm_tr * arm_len)) - lerp(R_base * 0.044, R_base * 0.018, arm_tr);

        float2 arm_base_l = C_base + float2(-R_base * 0.82 * facing, R_base * 0.44);
        float arm_len_l = arm_len * 0.88;
        float2 arm_dir_l = normalize(float2(-facing * 0.85, 0.50));
        float2 to_pl = p - arm_base_l;
        float arm_tl = clamp(dot(to_pl, arm_dir_l) / arm_len_l, 0.0, 1.0);
        float d_arm_l = length(to_pl - arm_dir_l * (arm_tl * arm_len_l)) - lerp(R_base * 0.044, R_base * 0.018, arm_tl);

        d_arms = min(d_arm_r, d_arm_l);
        // Pine needle tufts (bushy clusters along the branch tips)
        float2 tip_r = arm_base_r + arm_dir_r * arm_len;
        float2 tip_l = arm_base_l + arm_dir_l * arm_len_l;
        float d_pine_r = length(p - tip_r) - R_base * 0.12;
        float d_pine_l = length(p - tip_l) - R_base * 0.12;
        d_broom_straw = min(d_pine_r, d_pine_l);
    } else if (twigStyle >= 2.5) {
        // Style 3: Peppermint Candy Sticks in both hands
        float2 arm_base_r = C_base + float2(R_base * 0.80 * facing, R_base * 0.44);
        float cane_len = arm_len * 1.05;
        float2 cane_dir_r = normalize(float2(facing * 0.40, 0.90));
        float2 to_pr = p - arm_base_r;
        float ct_r = clamp(dot(to_pr, cane_dir_r) / cane_len, 0.0, 1.0);
        float d_stem_r = length(to_pr - cane_dir_r * (ct_r * cane_len)) - R_base * 0.038;
        float2 hook_cr = arm_base_r + cane_dir_r * cane_len + float2(facing * R_base * 0.06, 0.0);
        float d_hook_r = abs(length(p - hook_cr) - R_base * 0.065) - R_base * 0.038;
        d_hook_r = max(d_hook_r, hook_cr.y - p.y);

        float2 arm_base_l = C_base + float2(-R_base * 0.80 * facing, R_base * 0.44);
        float2 cane_dir_l = normalize(float2(-facing * 0.40, 0.90));
        float2 to_pl = p - arm_base_l;
        float ct_l = clamp(dot(to_pl, cane_dir_l) / cane_len, 0.0, 1.0);
        float d_stem_l = length(to_pl - cane_dir_l * (ct_l * cane_len)) - R_base * 0.038;
        float2 hook_cl = arm_base_l + cane_dir_l * cane_len + float2(-facing * R_base * 0.06, 0.0);
        float d_hook_l = abs(length(p - hook_cl) - R_base * 0.065) - R_base * 0.038;
        d_hook_l = max(d_hook_l, hook_cl.y - p.y);

        d_arms = min(min(d_stem_r, d_hook_r), min(d_stem_l, d_hook_l));
    } else if (twigStyle >= 1.5) {
        // Style 2: High celebratory waving arms
        float2 arm_base_r = C_base + float2(R_base * 0.80 * facing, R_base * 0.50);
        float2 arm_dir_r = normalize(float2(facing * 0.65, 0.85));
        float2 to_pr = p - arm_base_r;
        float arm_tr = clamp(dot(to_pr, arm_dir_r) / (arm_len * 1.15), 0.0, 1.0);
        float d_arm_r = length(to_pr - arm_dir_r * (arm_tr * arm_len * 1.15)) - lerp(R_base * 0.040, R_base * 0.016, arm_tr);

        float2 arm_base_l = C_base + float2(-R_base * 0.80 * facing, R_base * 0.50);
        float2 arm_dir_l = normalize(float2(-facing * 0.65, 0.85));
        float2 to_pl = p - arm_base_l;
        float arm_tl = clamp(dot(to_pl, arm_dir_l) / (arm_len * 1.15), 0.0, 1.0);
        float d_arm_l = length(to_pl - arm_dir_l * (arm_tl * arm_len * 1.15)) - lerp(R_base * 0.040, R_base * 0.016, arm_tl);

        d_arms = min(d_arm_r, d_arm_l);
    } else if (twigStyle >= 0.5) {
        // Style 1: Broomstick in hand
        float2 arm_base_l = C_base + float2(-R_base * 0.82 * facing, R_base * 0.44);
        float arm_len_l = arm_len * 0.88;
        float2 arm_dir_l = normalize(float2(-facing * 0.85, 0.50));
        float2 to_pl = p - arm_base_l;
        float arm_tl = clamp(dot(to_pl, arm_dir_l) / arm_len_l, 0.0, 1.0);
        float d_arm_l = length(to_pl - arm_dir_l * (arm_tl * arm_len_l)) - lerp(R_base * 0.040, R_base * 0.016, arm_tl);

        // Right arm holding broom
        float broom_x = C_base.x + facing * (R_base * 0.90);
        float2 arm_base_r = C_base + float2(R_base * 0.75 * facing, R_base * 0.38);
        float2 hand_pos = float2(broom_x, C_base.y + R_base * 0.42);
        float2 to_hand = p - arm_base_r;
        float2 arm_dir_r = normalize(hand_pos - arm_base_r);
        float arm_r_dist = length(hand_pos - arm_base_r);
        float arm_tr = clamp(dot(to_hand, arm_dir_r) / arm_r_dist, 0.0, 1.0);
        float d_arm_r = length(to_hand - arm_dir_r * (arm_tr * arm_r_dist)) - lerp(R_base * 0.042, R_base * 0.022, arm_tr);

        // Broomstick handle (runs from ground to above head)
        float handle_bottom = flat_bottom;
        float handle_top = C_head.y + R_head * 0.55;
        float handle_t = clamp((p.y - handle_bottom) / (handle_top - handle_bottom), 0.0, 1.0);
        float d_handle = length(p - float2(broom_x, lerp(handle_bottom, handle_top, handle_t))) - R_base * 0.022;

        // Broom straw head at the top
        float straw_y = handle_top + R_head * 0.28;
        float straw_h = R_head * 0.35;
        float straw_t = saturate((p.y - handle_top) / straw_h);
        float straw_w = lerp(R_head * 0.07, R_head * 0.22, straw_t);
        float d_straw = (p.y >= handle_top && p.y <= handle_top + straw_h) ? (abs(p.x - broom_x) - straw_w) : 1.0;
        d_straw = min(d_straw, length(p - float2(broom_x, handle_top + straw_h)) - straw_w);

        d_arms = min(d_arm_l, min(d_arm_r, d_handle));
        d_broom_straw = d_straw;
    } else {
        // Style 0: Classic Branching Twigs
        float2 arm_base_r = C_base + float2(R_base * 0.82 * facing, R_base * 0.44);
        float2 arm_dir_r = normalize(float2(facing * cos(armAngle), sin(armAngle)));
        float2 to_pr = p - arm_base_r;
        float arm_tr = clamp(dot(to_pr, arm_dir_r) / arm_len, 0.0, 1.0);
        float d_arm_r = length(to_pr - arm_dir_r * (arm_tr * arm_len)) - lerp(R_base * 0.044, R_base * 0.018, arm_tr);
        float2 fork_r_dir = normalize(arm_dir_r + float2(0.0, 0.55));
        float fork_len_r = arm_len * 0.28;
        float fork_tr = clamp(dot(p - (arm_base_r + arm_dir_r * (arm_len * 0.56)), fork_r_dir) / fork_len_r, 0.0, 1.0);
        float d_fork_r = length(p - (arm_base_r + arm_dir_r * (arm_len * 0.56) + fork_r_dir * (fork_tr * fork_len_r))) - R_base * 0.015;
        d_arm_r = min(d_arm_r, d_fork_r);

        float2 arm_base_l = C_base + float2(-R_base * 0.82 * facing, R_base * 0.44);
        float arm_len_l = arm_len * 0.88;
        float2 arm_dir_l = normalize(float2(-facing * 0.85, 0.50));
        float2 to_pl = p - arm_base_l;
        float arm_tl = clamp(dot(to_pl, arm_dir_l) / arm_len_l, 0.0, 1.0);
        float d_arm_l = length(to_pl - arm_dir_l * (arm_tl * arm_len_l)) - lerp(R_base * 0.044, R_base * 0.018, arm_tl);
        float2 fork_l_dir = normalize(arm_dir_l + float2(0.0, 0.55));
        float fork_len_l = arm_len_l * 0.28;
        float fork_tl = clamp(dot(p - (arm_base_l + arm_dir_l * (arm_len_l * 0.50)), fork_l_dir) / fork_len_l, 0.0, 1.0);
        float d_fork_l = length(p - (arm_base_l + arm_dir_l * (arm_len_l * 0.50) + fork_l_dir * (fork_tl * fork_len_l))) - R_base * 0.015;
        d_arm_l = min(d_arm_l, d_fork_l);

        d_arms = min(d_arm_r, d_arm_l);
    }

    float a_arms = 1.0 - smoothstep(0.0, 0.0035, d_arms);
    float a_straw = 1.0 - smoothstep(0.0, 0.0035, d_broom_straw);

    // --- Dynamically Scaled Knitted Scarf (at mixed neck junction) ---
    float y_neck = C_head.y - R_head * 0.82;
    float col_hw = R_head * 0.58;
    float col_hh = R_head * 0.13;
    float bow = (p.x * p.x) * (0.35 / max(R_head, 0.05));
    float2 p_col = float2(p.x, p.y - y_neck + bow);
    float d_col = length(max(abs(p_col) - float2(col_hw, col_hh), 0.0)) - (R_head * 0.055);
    float a_col = 1.0 - smoothstep(0.0, 0.0035, d_col);

    // Scarf Knot
    float2 knot_c = float2(facing * col_hw * 0.35, y_neck - col_hh * 0.6);
    float d_knot = length(p - knot_c) - (R_head * 0.13);
    float a_knot = 1.0 - smoothstep(0.0, 0.0035, d_knot);

    // Hanging Scarf Tail
    float2 to_tail = p - knot_c;
    float tail_tilt = facing * 0.12;
    float2 rot_tail = float2(to_tail.x - tail_tilt * to_tail.y, to_tail.y);
    float tail_w = R_head * 0.14;
    float tail_h = R_head * 0.38;
    float d_tail = length(max(abs(rot_tail + float2(0.0, tail_h * 0.5)) - float2(tail_w, tail_h * 0.5), 0.0)) - (R_head * 0.045);
    float a_tail = 1.0 - smoothstep(0.0, 0.0035, d_tail);
    float a_scarf = saturate(max(a_col, max(a_knot, a_tail)));

    // Distinct Scarf Palette (clean, rich festive combinations)
    int scarf_idx = int(round(abs(seed))) % 6;
    float3 scarf_main = float3(0.88, 0.15, 0.18); // Festive Red
    float3 scarf_accent = float3(0.96, 0.96, 0.94); // Cream White
    if (scarf_idx == 1) {
        scarf_main = float3(0.18, 0.42, 0.88); // Royal Winter Blue
        scarf_accent = float3(0.94, 0.96, 0.98);
    } else if (scarf_idx == 2) {
        scarf_main = float3(0.12, 0.62, 0.30); // Pine Emerald Green
        scarf_accent = float3(0.98, 0.94, 0.82);
    } else if (scarf_idx == 3) {
        scarf_main = float3(0.94, 0.54, 0.08); // Tangerine Gold Plaid
        scarf_accent = float3(0.98, 0.96, 0.90);
    } else if (scarf_idx == 4) {
        scarf_main = float3(0.62, 0.22, 0.68); // Heather Plum Polka Dots
        scarf_accent = float3(0.96, 0.92, 0.98);
    } else if (scarf_idx == 5) {
        scarf_main = float3(0.08, 0.64, 0.70); // Nordic Teal Stars
        scarf_accent = float3(0.98, 0.98, 0.98);
    }

    // Anti-aliased knit stripes & patterns (plaid, polka dots, snowflake stars, or diagonal stripes)
    float w_stripe = max(R_head * 0.62, 0.060);
    float stripe_t = 0.0;
    if (scarf_idx == 3) {
        // Tartan Plaid: Criss-cross woven grid
        float u_x = abs(frac((p.x * facing * 0.85 + (p.y - y_neck) * 0.85) / (w_stripe * 0.70)) - 0.5) * 2.0;
        float u_y = abs(frac((p.x * facing * 0.85 - (p.y - y_neck) * 0.85) / (w_stripe * 0.70)) - 0.5) * 2.0;
        stripe_t = smoothstep(0.40, 0.70, max(u_x, u_y));
    } else if (scarf_idx == 4) {
        // Polka Dots
        float2 dot_uv = float2((p.x * facing + 10.0) / (w_stripe * 0.65), (p.y - y_neck + 10.0) / (w_stripe * 0.65));
        float dot_d = length(frac(dot_uv) - 0.5);
        stripe_t = 1.0 - smoothstep(0.20, 0.28, dot_d);
    } else if (scarf_idx == 5) {
        // Nordic Snowflake Stars
        float2 star_uv = float2((p.x * facing + 10.0) / (w_stripe * 0.75), (p.y - y_neck + 10.0) / (w_stripe * 0.75));
        float2 star_d = abs(frac(star_uv) - 0.5);
        float star_v = star_d.x + star_d.y;
        stripe_t = 1.0 - smoothstep(0.18, 0.28, star_v);
    } else {
        // Diagonal knit stripes (indices 0, 1, 2)
        float u_col = (p.x * facing * 0.85 + (p.y - y_neck) * 0.85) / w_stripe;
        float s_col = sin(u_col * 3.14159265);
        float stripe_col = smoothstep(-0.35, 0.35, s_col);

        float u_tail = (rot_tail.x * facing * 0.85 + rot_tail.y * 0.85) / w_stripe;
        float s_tail = sin(u_tail * 3.14159265);
        float stripe_tail = smoothstep(-0.35, 0.35, s_tail);

        stripe_t = (a_tail > a_col && a_tail > a_knot) ? stripe_tail : stripe_col;
    }
    float3 scarf_col = lerp(scarf_accent, scarf_main, stripe_t);

    // 3D volume lighting on scarf collar
    float col_lit = 0.88 + 0.16 * saturate((p.y - (y_neck - col_hh * 1.5)) / max(col_hh * 2.5, 0.01));
    scarf_col *= col_lit;
    if (a_knot > 0.0) scarf_col += float3(0.05, 0.05, 0.05) * a_knot;

    // --- Hats & Headwear (Top Hat, Beanie, Tin Bucket, Santa Cap, Ear Muffs, Pumpkin Head, or Bare) ---
    float d_hat = 1.0;
    float d_hat_band = 1.0;
    float d_pompom = 1.0;
    float3 hat_col = float3(0.12, 0.12, 0.14); // Black default
    float3 band_col = float3(0.85, 0.15, 0.18); // Red ribbon
    bool is_pumpkin_head = (hatStyle >= 5.5);

    float2 hat_base = C_head + float2(0.0, R_head * 0.86);

    if (hatStyle < 0.5) {
        // Style 0: Classic Top Hat
        float2 p_hat = p - hat_base;
        // Brim
        float d_brim = length(max(abs(p_hat) - float2(R_head * 0.76, R_head * 0.038), 0.0)) - R_head * 0.030;
        // Crown
        float2 crown_c = hat_base + float2(0.0, R_head * 0.44);
        float d_crown = length(max(abs(p - crown_c) - float2(R_head * 0.48, R_head * 0.36), 0.0)) - R_head * 0.035;
        d_hat = min(d_brim, d_crown);

        // Red silk ribbon band above brim
        float2 band_c = hat_base + float2(0.0, R_head * 0.14);
        d_hat_band = length(max(abs(p - band_c) - float2(R_head * 0.49, R_head * 0.07), 0.0)) - R_head * 0.020;
    } else if (hatStyle < 1.5) {
        // Style 1: Knitted Winter Beanie with fluffy Pom-pom
        float2 p_hat = p - hat_base;
        // Ribbed cuff
        float d_cuff = length(max(abs(p_hat) - float2(R_head * 0.62, R_head * 0.075), 0.0)) - R_head * 0.040;
        // Dome cap
        float2 dome_c = hat_base + float2(0.0, R_head * 0.12);
        float d_dome = (length((p - dome_c) / float2(R_head * 0.62, R_head * 0.56)) - 1.0) * (R_head * 0.56);
        d_dome = max(d_dome, hat_base.y - p.y);
        d_hat = min(d_cuff, d_dome);
        hat_col = scarf_main;

        // Fluffy pom-pom ball on top
        float2 pompom_c = hat_base + float2(0.0, R_head * 0.66);
        d_pompom = length(p - pompom_c) - R_head * 0.19;
    } else if (hatStyle < 2.5) {
        // Style 2: Playful Galvanized Tin Bucket (tilted)
        float bucket_angle = facing * 0.14;
        float cos_b = cos(bucket_angle);
        float sin_b = sin(bucket_angle);
        float2 p_rot = p - hat_base;
        float2 p_buck = float2(p_rot.x * cos_b + p_rot.y * sin_b, -p_rot.x * sin_b + p_rot.y * cos_b);
        float buck_h = R_head * 0.56;
        float buck_t = saturate(p_buck.y / buck_h);
        float buck_w = lerp(R_head * 0.64, R_head * 0.44, buck_t);
        d_hat = (p_buck.y >= 0.0 && p_buck.y <= buck_h) ? (abs(p_buck.x) - buck_w) : 1.0;
        d_hat = min(d_hat, length(max(abs(p_buck - float2(0.0, 0.02)) - float2(R_head * 0.66, R_head * 0.04), 0.0)) - R_head * 0.02);
        hat_col = float3(0.72, 0.76, 0.80); // Zinc metal tin
    } else if (hatStyle < 3.5) {
        // Style 3: Bare (no hat)
    } else if (hatStyle < 4.5) {
        // Style 4: Santa / Elf Cap
        float2 p_hat = p - hat_base;
        float d_cuff = length(max(abs(p_hat) - float2(R_head * 0.64, R_head * 0.075), 0.0)) - R_head * 0.040;
        float2 tip = hat_base + float2(facing * R_head * 0.68, R_head * 0.38);
        float2 to_tip = p - hat_base;
        float2 cone_dir = normalize(tip - hat_base);
        float cone_len = length(tip - hat_base);
        float cone_t = clamp(dot(to_tip, cone_dir) / cone_len, 0.0, 1.0);
        float cone_w = lerp(R_head * 0.60, R_head * 0.08, cone_t);
        float d_cone = length(to_tip - cone_dir * (cone_t * cone_len)) - cone_w;
        d_hat = min(d_cuff, d_cone);
        hat_col = float3(0.88, 0.12, 0.15); // Santa red
        band_col = float3(0.96, 0.96, 0.95); // White fur trim
        d_hat_band = d_cuff;
        d_pompom = length(p - tip) - R_head * 0.16;
    } else if (hatStyle < 5.5) {
        // Style 5: Cozy Ear Muffs
        float2 pad_l = C_head + float2(-R_head * 0.94, R_head * 0.05);
        float2 pad_r = C_head + float2(R_head * 0.94, R_head * 0.05);
        float d_pad_l = length((p - pad_l) / float2(0.8, 1.2)) - R_head * 0.22;
        float d_pad_r = length((p - pad_r) / float2(0.8, 1.2)) - R_head * 0.22;
        float d_pads = min(d_pad_l, d_pad_r);

        float2 band_c = C_head + float2(0.0, R_head * 0.15);
        float d_arch = abs(length((p - band_c) / float2(0.94, 0.88)) - R_head * 1.02) - R_head * 0.035;
        d_arch = max(d_arch, band_c.y - p.y);

        d_hat = min(d_pads, d_arch);
        hat_col = scarf_main;
        band_col = float3(0.20, 0.20, 0.22);
        if (d_arch < d_pads) hat_col = band_col;
    } else {
        // Style 6: Jack-o'-lantern Pumpkin Head (Halloween mode!)
        // Green pumpkin stem stalk
        float2 stem_base = C_head + float2(0.0, R_head * 0.96);
        float2 stem_tip = stem_base + float2(facing * R_head * 0.16, R_head * 0.26);
        float2 to_st = p - stem_base;
        float2 st_dir = normalize(stem_tip - stem_base);
        float st_len = length(stem_tip - stem_base);
        float st_t = clamp(dot(to_st, st_dir) / st_len, 0.0, 1.0);
        float d_stem = length(to_st - st_dir * (st_t * st_len)) - lerp(R_head * 0.07, R_head * 0.03, st_t);
        d_hat = d_stem;
        hat_col = float3(0.24, 0.54, 0.15); // Leafy green stalk
    }

    float a_hat = 1.0 - smoothstep(0.0, 0.0035, d_hat);
    float a_hat_band = 1.0 - smoothstep(0.0, 0.0035, d_hat_band);
    float a_pompom = 1.0 - smoothstep(0.0, 0.0035, d_pompom);

    // --- Face Details & Accessories ---
    // Coal Buttons down Base Ball (scale dynamically with R_base)
    float btn_r = R_base * 0.052;
    float d_b1 = length(p - (C_base + float2(0.0, R_base * 0.48))) - btn_r;
    float d_b2 = length(p - (C_base + float2(0.0, R_base * 0.17))) - btn_r;
    float d_b3 = length(p - (C_base - float2(0.0, R_base * 0.14))) - btn_r;
    float d_buttons = min(d_b1, min(d_b2, d_b3));
    float a_buttons = 1.0 - smoothstep(0.0, 0.0025, d_buttons);

    // Cute Rounded Carrot Nose on Head Ball (scale dynamically with R_head)
    float2 nose_base = C_head + float2(facing * R_head * 0.10, -R_head * 0.08);
    float2 np = p - nose_base;
    float nose_len = R_head * 0.48;
    float nt = clamp((np.x * facing) / nose_len, 0.0, 1.0);
    float nw = lerp(R_head * 0.13, R_head * 0.032, nt);
    float d_nose = (np.x * facing >= 0.0 && np.x * facing <= nose_len) ? (abs(np.y) - nw) : 1.0;
    d_nose = min(d_nose, length(p - (nose_base + float2(facing * nose_len, 0.0))) - R_head * 0.032);
    float a_nose = 1.0 - smoothstep(0.0, 0.003, d_nose);
    float3 carrot_col = float3(1.0, 0.52, 0.06);

    // Cute Glossy Coal Eyes & Glints on Head Ball (scale dynamically with R_head)
    float eye_r = R_head * 0.098;
    float2 eye_l = C_head + float2(facing * R_head * 0.09 - R_head * 0.30, R_head * 0.26);
    float2 eye_r_pos = C_head + float2(facing * R_head * 0.09 + R_head * 0.30, R_head * 0.26);
    float d_eyes = min(length(p - eye_l), length(p - eye_r_pos)) - eye_r;
    float a_eyes = 1.0 - smoothstep(0.0, 0.0025, d_eyes);
    float glint_r = eye_r * 0.33;
    float2 glint_l = eye_l + float2(facing * eye_r * 0.28, eye_r * 0.28);
    float2 glint_r_pos = eye_r_pos + float2(facing * eye_r * 0.28, eye_r * 0.28);
    float d_glint = min(length(p - glint_l), length(p - glint_r_pos)) - glint_r;
    float a_glint = 1.0 - smoothstep(0.0, 0.002, d_glint);

    // Sweet Curved Coal Smile (scale dynamically with R_head)
    float d_smile = 1.0;
    float sm_pebble_r = R_head * 0.042;
    for (int sm = -2; sm <= 2; sm++) {
        float sm_t = float(sm) / 2.0;
        float sm_x = sm_t * (R_head * 0.30) + facing * (R_head * 0.09);
        float sm_y = -R_head * 0.33 + (sm_t * sm_t) * (R_head * 0.10);
        d_smile = min(d_smile, length(p - (C_head + float2(sm_x, sm_y))) - sm_pebble_r);
    }
    float a_smile = 1.0 - smoothstep(0.0, 0.002, d_smile);

    // If pumpkin head in Halloween mode: Scary slanted glowing eyes, carved nose & jagged fang grin!
    if (is_pumpkin_head) {
        // Angry inward-slanted triangular eyes
        float2 el = p - eye_l;
        float2 er = p - eye_r_pos;
        float cs_e = cos(0.42);
        float sn_e = sin(0.42);
        float2 elr = float2(el.x * cs_e - el.y * sn_e, el.x * sn_e + el.y * cs_e);
        float2 err = float2(er.x * cs_e + er.y * sn_e, -er.x * sn_e + er.y * cs_e);
        float eye_pw = R_head * 0.22;
        float d_peyel = max(abs(elr.x) * 0.88 + elr.y * 0.48, -elr.y - R_head * 0.03) - eye_pw * 0.48;
        float d_peyer = max(abs(err.x) * 0.88 + err.y * 0.48, -err.y - R_head * 0.03) - eye_pw * 0.48;
        // Carved triangular nose
        float2 pn = p - (C_head + float2(facing * R_head * 0.09, -R_head * 0.02));
        float d_pnose = max(abs(pn.x) * 0.90 + pn.y * 0.45, -pn.y - R_head * 0.02) - R_head * 0.075;
        d_eyes = min(min(d_peyel, d_peyer), d_pnose);
        a_eyes = 1.0 - smoothstep(0.0, 0.003, d_eyes);

        // Wide jagged jack-o'-lantern fang grin
        float2 pm = p - (C_head + float2(facing * R_head * 0.09, -R_head * 0.30));
        float mw = R_head * 0.46;
        float mx_t = clamp(pm.x / mw, -1.0, 1.0);
        float curve_y = (mx_t * mx_t) * R_head * 0.16;
        float fang_top = curve_y + R_head * 0.09 - abs(frac(pm.x / (R_head * 0.16) + 0.5) - 0.5) * R_head * 0.18;
        float fang_bot = curve_y - R_head * 0.11 + abs(frac(pm.x / (R_head * 0.16)) - 0.5) * R_head * 0.16;
        float d_pgrin = max(abs(pm.x) - mw, max(fang_bot - pm.y, pm.y - fang_top));
        d_smile = d_pgrin;
        a_smile = 1.0 - smoothstep(0.0, 0.003, d_smile);
        a_nose = 0.0;
    }

    // Discard outer quad pixels
    if (a_snow <= 0.001 && a_arms <= 0.001 && a_straw <= 0.001 && a_nose <= 0.001 && a_scarf <= 0.001 && a_hat <= 0.001 && a_pompom <= 0.001) discard;

    // 3D Spherical Volumetric Normals
    float z_h = sqrt(max(0.001, 1.0 - saturate(dot(p_h / R_head, p_h / R_head))));
    float3 N_h = normalize(float3(p_h / R_head, z_h));

    float z_b = sqrt(max(0.001, 1.0 - saturate(dot(p_b / R_base, p_b / R_base))));
    float3 N_b = normalize(float3(p_b / R_base, z_b));

    // Smoothly tilt base normal near the flat bottom
    float flat_t = smoothstep(flat_bottom + R_base * 0.20, flat_bottom, p.y);
    float3 N_flat = normalize(float3(p_b.x / R_base * 0.45, -0.45, z_b * 0.75));
    N_b = normalize(lerp(N_b, N_flat, flat_t * 0.70));

    // Smoothly mix normals between lower and upper snowballs at the neck junction
    float w_h = smoothstep(-0.025, 0.025, d_base - d_head);
    float3 N = normalize(lerp(N_b, N_h, w_h));

    // Matte snow shading matching pileFragment texture & palette
    float3 sun_dir = normalize(float3(-0.45, 0.65, 0.60));
    float diff = saturate(dot(N, sun_dir) * 0.38 + 0.62);

    // Soft neck ambient occlusion where the two snowballs are mixed
    float neck_ao = 0.92 + 0.08 * abs(w_h * 2.0 - 1.0);

    // Exact snowpile palette, top rim highlight, pixel grain & crystal twinkle
    float3 shadow_snow = lerp(float3(0.72, 0.78, 0.88), shadowTint.rgb, shadowTint.a);
    float3 lit_snow = lerp(float3(0.925, 0.94, 0.965), min(shadowTint.rgb * 1.18, float3(1.0, 1.0, 1.0)), shadowTint.a * 0.2);
    float3 col_snow = lerp(shadow_snow, lit_snow, diff) * neck_ao;
    col_snow = lerp(col_snow, float3(0.975, 0.982, 0.995), saturate(N.y * 0.55) * 0.45);
    col_snow += (hash(floor(i.position.xy)) - 0.5) * 0.02;
    float twinkle_seed = hash(floor(i.position.xy * 0.5) + 31.7);
    if (twinkle_seed > 0.992) {
        float twinkle = pow(saturate(sin(time * (0.6 + twinkle_seed * 1.8) + twinkle_seed * 90.0)), 28.0);
        col_snow = lerp(col_snow, float3(1.0, 1.0, 1.0), twinkle * 0.65);
    }
    // Softly blend base into snowpile top highlight
    float base_blend = smoothstep(flat_bottom, flat_bottom + R_base * 0.35, p.y);
    col_snow = lerp(lit_snow, col_snow, base_blend);

    if (is_pumpkin_head) {
        float rib = sin(p_h.x * 26.0 / max(R_head, 0.01)) * 0.075;
        float3 col_pumpkin = float3(0.86, 0.34, 0.03) * (0.76 + 0.24 * diff + rib);
        col_snow = lerp(col_snow, col_pumpkin, w_h);
    }

    // Accessory colors
    float3 coal_col = float3(0.10, 0.10, 0.12);
    float3 eye_col = lerp(coal_col, float3(1.0, 1.0, 1.0), a_glint);
    if (is_pumpkin_head) {
        float flicker = 0.95 + 0.18 * sin(time * 9.0 + i.position.x) + 0.08 * sin(time * 21.0);
        float3 candle_glow = float3(1.0, 0.72, 0.12) * 1.25 * flicker;
        eye_col = candle_glow;
        coal_col = candle_glow;
    }

    float3 arm_col = float3(0.38, 0.22, 0.12) * (0.80 + 0.20 * diff);
    if (twigStyle >= 2.5 && twigStyle < 3.5) {
        // Peppermint Candy Cane stripes
        float candy_stripe = step(0.0, sin((p.x + p.y) * 80.0));
        arm_col = lerp(float3(0.96, 0.96, 0.95), float3(0.90, 0.12, 0.15), candy_stripe);
    }

    float3 straw_col = (twigStyle >= 3.5) ? float3(0.12, 0.46, 0.18) : (float3(0.84, 0.70, 0.38) * (0.85 + 0.15 * diff));
    scarf_col *= (0.85 + 0.15 * diff);
    hat_col *= (0.82 + 0.18 * diff);
    band_col *= (0.85 + 0.15 * diff);

    // Composite front-to-back:
    // 1. Arm & broom/needle layer (behind snow body)
    float3 arm_total_col = lerp(arm_col, straw_col, a_straw);
    float arm_total_alpha = saturate(a_arms + a_straw);
    // Apply scene lighting (Halloween moonlight, candlelight, and rim) so snowmen match the snowpile
    float3 scene_light = lerp(float3(1.0, 1.0, 1.0), light.rgb, 0.92);
    arm_total_col *= scene_light;
    arm_total_col = lerp(arm_total_col, candle, i.warm * 0.45);
    float4 arm_layer = float4(arm_total_col * arm_total_alpha, arm_total_alpha);

    // 2. Snow body layer
    float3 body_col = col_snow;
    if (w_h < 0.6) {
        body_col = lerp(body_col, coal_col, a_buttons);
    }
    body_col = lerp(body_col, scarf_col, a_scarf);
    if (w_h > 0.4) {
        body_col = lerp(body_col, coal_col, a_smile);
        body_col = lerp(body_col, eye_col, a_eyes);
        if (!is_pumpkin_head) {
            body_col = lerp(body_col, carrot_col, a_nose);
        }
    }

    // 3. Hat layer (atop head)
    if (a_hat > 0.0 || a_pompom > 0.0) {
        float3 final_hat = hat_col;
        if (a_hat_band > 0.0) final_hat = lerp(final_hat, band_col, a_hat_band);
        if (a_pompom > 0.0) final_hat = lerp(final_hat, float3(0.96, 0.96, 0.95), a_pompom);
        float hat_a = saturate(a_hat + a_pompom);
        body_col = lerp(body_col, final_hat, hat_a);
    }

    // Dim snow & clothes with scene lighting, keeping glowing pumpkin eyes/mouth bright
    float keep_glow = is_pumpkin_head ? saturate(a_eyes + a_smile) : 0.0;
    body_col = lerp(body_col * scene_light, body_col, keep_glow);
    body_col = lerp(body_col, candle, i.warm * 0.45 * (1.0 - keep_glow));
    body_col = lerp(body_col, rim.rgb, rim.a * (1.0 - keep_glow) * 0.35);

    float total_alpha = saturate(max(a_snow, a_scarf) + a_nose + a_hat + a_pompom);
    if (on_window > 0.5) {
        float cut = smoothstep(flat_bottom - 0.002, flat_bottom + 0.002, p.y);
        total_alpha *= cut;
        arm_layer *= cut;
    }
    float4 body_layer = float4(body_col * total_alpha, total_alpha);

    // Composite arms behind body
    return body_layer + arm_layer * (1.0 - body_layer.a);
}

// Hanging Flexible String/Chain extending along a 2D quadratic Bezier curve from P0=(0,0) via P1=(ghost.zw) to P2=(pose.xy)
// ghost.y = chain rest length in pixels (quad size = chain_h * 2.2 centered at P0)
float4 chainColor(SpriteOut i, float2 p) {
    float h = max(i.ghost.y, 1.0);
    float2 pos = p * (h * 2.2);
    float2 P1 = i.ghost.zw;
    float2 P2 = i.pose.xy;

    float min_d = 1e6;
    float best_perp = 0.0;
    float best_arc = 0.0;
    float cum_arc = 0.0;
    float2 prev = float2(0.0, 0.0);

    const int SEGS = 14;
    [unroll]
    for (int s = 1; s <= SEGS; s++) {
        float t = float(s) / float(SEGS);
        float u = 1.0 - t;
        float2 cur = 2.0 * u * t * P1 + (t * t) * P2;
        float2 seg = cur - prev;
        float seg_len = max(length(seg), 0.001);
        float proj = saturate(dot(pos - prev, seg) / (seg_len * seg_len));
        float2 closest = prev + seg * proj;
        float2 diff = pos - closest;
        float d = length(diff);
        if (d < min_d) {
            min_d = d;
            float2 n = float2(-seg.y, seg.x) / seg_len;
            best_perp = dot(diff, n);
            best_arc = cum_arc + proj * seg_len;
        }
        cum_arc += seg_len;
        prev = cur;
    }

    if (min_d > 5.5) discard;

    float link_step = 9.5;
    float link_t = frac(best_arc / link_step) - 0.5;
    float link_idx = floor(best_arc / link_step);
    float is_front = (fmod(link_idx, 2.0) < 0.5) ? 1.0 : 0.0;
    float link_w = is_front > 0.5 ? 3.0 : 1.45;
    float d_link = abs(length(float2(best_perp / link_w, link_t * 2.0)) - 0.68) - 0.26;
    float a = 1.0 - smoothstep(-0.26, 0.26, d_link);
    if (a < 0.02) discard;

    float rim = 0.72 + 0.45 * (0.5 - link_t) + 0.20 * (1.0 - abs(best_perp) / max(link_w, 0.5));
    float3 col = float3(0.36, 0.37, 0.42) * rim;
    if (dynamic_lighting > 0.5) col *= 0.72;
    return float4(col * a, a);
}

// Street Stand Lamp Pole extending from ground up to lantern head (ghost[0] = -16.0)
// ghost.y = pole_height in pixels, ghost.z = display_height in pixels
float4 streetPoleColor(SpriteOut i, float2 p) {
    float h = max(i.ghost.y, 1.0);
    float disp_h = max(i.ghost.z, 400.0);
    float scale = clamp(disp_h / 900.0, 0.75, 1.45);
    float px_x = p.x * h;
    float py = (p.y + 0.5) * h; // 0 at bottom (ground), h at top (lantern head)
    if (py < 0.0 || py > h) discard;

    // Tapered wrought-iron pole: wider ornate base pedestal, slender shaft, top collar
    float base_t = 1.0 - saturate(py / (36.0 * scale));
    float collar_t = smoothstep(h - 22.0 * scale, h - 6.0 * scale, py);
    float half_w = lerp(3.4, 5.2, 1.0 - py / h) * scale;
    half_w += base_t * base_t * 10.0 * scale;
    half_w += collar_t * 4.5 * scale;
    // Decorative mid-ring
    float mid_ring = exp(-pow((py - h * 0.32) / (4.0 * scale), 2.0)) * 2.5 * scale;
    half_w += mid_ring;

    float d = abs(px_x) - half_w;
    float a = 1.0 - smoothstep(-1.0, 1.0, d);
    if (a < 0.02) discard;
    float shade = 0.72 + 0.38 * (1.0 - abs(px_x) / max(half_w, 0.5));
    float3 col = float3(0.14, 0.14, 0.17) * shade;
    // Subtle warm top highlight from the lantern above
    col += light_color.rgb * collar_t * 0.22 * light_intensity;
    return float4(col * a, a);
}

// Placed Dynamic Light Fixtures (ghost[0] = -14.0)
// ghost.w: 0 = HangingLamp, 1 = PointLight, 2 = StreetLamp head, 3 = FloodLight
float4 lightOrbColor(SpriteOut i, float2 p) {
    float t = i.ghost.y;
    float ang = i.ghost.z;
    float kind = i.ghost.w;
    float aa = 0.012;
    float3 lc = light_color.rgb;
    float pulse = 0.94 + 0.06 * sin(t * 3.5);

    // 1. PointLight: upgraded radiant orb with crisp incandescent core, inner corona, & soft bloom
    if (kind > 0.5 && kind < 1.5) {
        float r = length(p);
        float core = 1.0 - smoothstep(0.028, 0.062, r);
        float corona = exp(-r * r * 55.0) * 0.92 * (0.96 + 0.04 * sin(t * 4.2));
        float halo = exp(-r * r * 9.5) * 0.78 * pulse;
        float glint = exp(-abs(p.x) * 42.0) * exp(-abs(p.y) * 10.0) + exp(-abs(p.y) * 42.0) * exp(-abs(p.x) * 10.0);
        float a = saturate(max(core, max(corona, halo + glint * 0.18)));
        if (a < 0.004) discard;
        float3 col = lc * (halo + glint * 0.25) * light_intensity;
        col = lerp(col, lerp(lc, float3(1.0, 0.98, 0.95), 0.55), corona * 0.85);
        col = lerp(col, float3(1.0, 1.0, 1.0), core);
        return float4(col * a, a);
    }

    // 2. StreetLamp head: Victorian wrought-iron lantern atop pole
    if (kind > 1.5 && kind < 2.5) {
        float2 lp = p;
        float glass_t = saturate((lp.y + 0.06) / 0.16);
        float glass_w = lerp(0.075, 0.115, glass_t);
        float d_glass = max(abs(lp.x) - glass_w, max(-0.06 - lp.y, lp.y - 0.10));
        float a_glass = 1.0 - smoothstep(-aa, aa, d_glass);

        float cap_t = saturate((lp.y - 0.10) / 0.10);
        float cap_w = lerp(0.15, 0.02, cap_t);
        float d_cap = max(abs(lp.x) - cap_w, max(0.10 - lp.y, lp.y - 0.20));
        float a_cap = 1.0 - smoothstep(-aa, aa, d_cap);

        float d_base = max(abs(lp.x) - 0.085, max(-0.09 - lp.y, lp.y + 0.06));
        float a_base = 1.0 - smoothstep(-aa, aa, d_base);
        float a_bars = (1.0 - smoothstep(-0.008, 0.008, abs(abs(lp.x) - glass_w * 0.92) - 0.008)) * a_glass;
        float a_frame = saturate(max(max(a_cap, a_base), a_bars));

        float2 bp = lp - float2(0.0, 0.02);
        float br = length(bp);
        float bulb = 1.0 - smoothstep(0.04, 0.085, br);
        float halo = exp(-br * br * 11.0) * 0.78 * pulse;

        float a = saturate(max(max(a_frame, a_glass * 0.75), max(bulb, halo)));
        if (a < 0.004) discard;
        float3 col = lc * halo * light_intensity;
        col = lerp(col, lerp(lc, float3(1.0, 1.0, 0.95), 0.45), a_glass * 0.8);
        col = lerp(col, lerp(lc, float3(1.0, 1.0, 1.0), 0.80), bulb);
        col = lerp(col, float3(0.13, 0.13, 0.16), a_frame);
        return float4(col * a, a);
    }

    // 0. HangingLamp & 3. FloodLight: Pivot at exact connector ring (0, 0) so chain and ring never detach!
    bool flood = kind > 2.5;
    float cs = cos(-ang);
    float sn = sin(-ang);
    p = float2(p.x * cs - p.y * sn, p.x * sn + p.y * cs);

    // Connector ring at (0, 0) matching chain end
    float d_ring = length(p) - 0.032;
    float a_ring = 1.0 - smoothstep(-aa, aa, d_ring);

    // Smooth curved bell/dome lamp hood below the ring (p.y from -0.18 to -0.01)
    float hood_t = saturate((p.y + 0.18) / 0.17);
    float max_w = flood ? 0.34 : 0.25;
    float hood_w = lerp(max_w, 0.055, pow(hood_t, 1.35));
    float d_hood_x = abs(p.x) - hood_w;
    float d_hood_y = max(-0.18 - p.y, p.y + 0.01);
    float d_hood = max(d_hood_x, d_hood_y);
    float a_hood = 1.0 - smoothstep(-aa, aa, d_hood);

    // Warm glowing bulb & soft radial bloom at p = (0.0, -0.196) (~22px below ring)
    float2 bp = p - float2(0.0, -0.196);
    float br = length(bp);
    float bulb = (1.0 - smoothstep(0.05, 0.11, br)) * smoothstep(-0.15, -0.18, p.y);
    float halo = exp(-br * br * 12.0) * 0.72 * pulse;

    float a = saturate(max(max(a_hood, a_ring), max(bulb, halo)));
    if (a < 0.004) discard;

    float hood_shade = 0.78 + 0.35 * (1.0 - abs(p.x) / max(hood_w, 0.01));
    float3 hood_col = float3(0.16, 0.16, 0.19) * hood_shade;
    float rim_warm = smoothstep(-0.145, -0.18, p.y) * 0.35;
    hood_col += float3(1.0, 0.78, 0.42) * rim_warm;

    float3 col = lc * halo * light_intensity;
    col = lerp(col, lerp(lc, float3(1.0, 1.0, 1.0), 0.72), bulb);
    col = lerp(col, float3(0.32, 0.32, 0.36), a_ring);
    col = lerp(col, hood_col, a_hood);
    return float4(col * a, a);
}

// Clinging 3D Snow Splat Shader
float4 splatColor(SpriteOut i, float2 p) {
    float seed = i.ghost.y;
    float sag = i.ghost.z;
    float melt = i.ghost.w;

    float r = length(p);
    float angle = atan2(p.y, p.x);

    // Radial lobes with splatter noise
    float lobe = 0.38 + 0.12 * sin(angle * 5.0 + seed * 15.0) * cos(angle * 3.0 + 1.2)
               + 0.06 * sin(angle * 8.0 + seed * 7.0);

    // Downward drip sag lobes at the bottom
    if (p.y < 0.0) {
        float drip = pow(saturate(-p.y * 2.2), 1.8) * saturate(cos(p.x * 24.0 + seed * 9.0));
        lobe += drip * 0.18;
    }

    float mask = 1.0 - smoothstep(lobe - 0.04, lobe + 0.01, r);
    float a = mask * i.alpha * saturate(1.0 - melt * 0.6);
    if (a < 0.003) discard;

    // 3D dome profile
    float z_val = sqrt(max(0.01, 1.0 - pow(saturate(r / max(lobe, 0.01)), 2.0)));
    float3 N = normalize(float3(p.x / max(lobe, 0.01), p.y / max(lobe, 0.01), z_val));

    float3 sun_dir = normalize(float3(-0.4, 0.7, 0.5));
    float diff = saturate((dot(N, sun_dir) + 0.3) / 1.3);

    float3 snow = lerp(float3(0.76, 0.83, 0.94), float3(0.98, 0.99, 1.0), diff);
    snow = lerp(snow, float3(1.0, 1.0, 1.0), pow(z_val, 2.0) * 0.4);

    return float4(snow * a, a);
}

// Crisply defined matte snowball shader matching snowpile texture
float4 snowballColor(SpriteOut i, float2 p) {
    float r = length(p);
    float d_ball = r - 0.48;
    float a = 1.0 - smoothstep(0.0, 0.004, d_ball);
    if (a < 0.003) discard;

    // Volumetric 3D sphere normal
    float z_val = sqrt(max(0.01, 1.0 - dot(p / 0.48, p / 0.48)));
    float3 N = normalize(float3(p.x / 0.48, p.y / 0.48, z_val));

    // Exact snowpile palette, top rim highlight, pixel grain & crystal twinkle
    float3 sun_dir = normalize(float3(-0.4, 0.65, 0.6));
    float diff = saturate(dot(N, sun_dir) * 0.38 + 0.62);

    float3 shadow_tint = lerp(float3(0.72, 0.78, 0.88), shadowTint.rgb, shadowTint.a);
    float3 lit_tint = lerp(float3(0.925, 0.94, 0.965), min(shadowTint.rgb * 1.18, float3(1.0, 1.0, 1.0)), shadowTint.a * 0.2);
    float3 snow = lerp(shadow_tint, lit_tint, diff);
    snow = lerp(snow, float3(0.975, 0.982, 0.995), saturate(N.y * 0.55) * 0.45);
    snow += (hash(floor(i.position.xy)) - 0.5) * 0.02;
    float twinkle_seed = hash(floor(i.position.xy * 0.5) + 31.7);
    if (twinkle_seed > 0.992) {
        float twinkle = pow(saturate(sin(time * (0.6 + twinkle_seed * 1.8) + twinkle_seed * 90.0)), 28.0);
        snow = lerp(snow, float3(1.0, 1.0, 1.0), twinkle * 0.65);
    }
    float3 scene_light = lerp(float3(1.0, 1.0, 1.0), light.rgb, 0.92);
    snow *= scene_light;
    snow = lerp(snow, candle, i.warm * 0.45);

    return float4(snow * a, a);
}

float4 spriteFragment(SpriteOut i) : SV_Target {
    // Quad coordinates run down the screen; velocities run up.
    float2 p = float2(i.coord.x - 0.5, 0.5 - i.coord.y);
    float2 q = p;
    float side = 1.0;
    float cover = 0.0;
    float inside = 0.0;
    [branch] if (i.ghost.x > 0.0) {
        inside = ghostShape(p, i.spin, i.ghost, i.pose, i.mood.xy, q, side, cover);
    }
    // Gradients are taken outside any branch, where every graphics card has them for all four pixels of a block.
    // A sprite's pixels all take the same branch, so a ghost's are its own.
    float2 slope = float2(ddx(inside), -ddy(inside));
    [branch] if (i.ghost.x <= -13.5 && i.ghost.x >= -14.5) {
        return lightOrbColor(i, p);
    }
    [branch] if (i.ghost.x <= -14.5 && i.ghost.x >= -15.5) {
        return chainColor(i, p);
    }
    [branch] if (i.ghost.x <= -15.5 && i.ghost.x >= -16.5) {
        return streetPoleColor(i, p);
    }

    float4 out_col = float4(0.0, 0.0, 0.0, 0.0);
    [branch] if (i.ghost.x > 0.0) {
        out_col = ghostColor(i, p, q, side, cover, inside, slope);
    } else if (i.ghost.x <= -0.5 && i.ghost.x >= -1.5) {
        out_col = snowmanColor(i, p);
    } else if (i.ghost.x <= -1.5 && i.ghost.x >= -2.5) {
        out_col = splatColor(i, p);
    } else if (i.ghost.x <= -3.5 && i.ghost.x >= -4.5) {
        out_col = snowballColor(i, p);
    } else if (i.ghost.x <= -5.5 && i.ghost.x >= -6.5) {
        discard;
    } else if (i.leaf.x != 0.0) {
        out_col = leafSmear(i, p);
    } else if (i.rain.x > 0.0) {
        float4 water = rainAt(i, p);
        if (water.a < 0.002) discard;
        out_col = water;
    } else {
        float2 half_ = i.streak * 0.5;
        float span = dot(half_, half_);
        float t = span > 0.0 ? clamp(dot(p, half_) / span, -1.0, 1.0) : 0.0;
        float2 d = p - half_ * t;
        float r = length(d) / max(i.radius, 0.001);
        float shading = 0.0;
        if (i.lump > 0.0) {
            float angle = atan2(d.y, d.x) + i.spin;
            r /= 1.0 + 0.14 * sin(3.0 * angle) + 0.08 * sin(5.0 * angle + i.lump * 21.0) + 0.05 * sin(2.0 * angle + i.lump * 9.0);
            shading = saturate(dot(d / max(i.radius, 0.001), float2(0.45, -0.6))) * 0.4;
        }
        // Brighter at the head, where the flake is now, than at the tail, where it was.
        float head = span > 0.0 ? 0.15 + 0.85 * pow(t * 0.5 + 0.5, 1.5) : 1.0;
        float a = (1.0 - smoothstep(lerp(0.6, 0.0, i.soft), 1.0, r)) * i.alpha * head;
        if (a < 0.002) discard;
        if (minecraft_snow > 0.5) {
            // Authentic Minecraft snow crystal particles (+ cross, X diamond, and 2x2 pixel)
            int2 g = int2(floor((p + 0.5) * 5.0));
            if (g.x < 0 || g.x > 4 || g.y < 0 || g.y > 4) discard;
            float kind_s = hash(floor(i.position.xy * 0.08 + float2(i.soft * 13.0, 0.0)));
            bool hit_px = false;
            if (kind_s < 0.40) {
                hit_px = (g.x == 2 && g.y >= 1 && g.y <= 3) || (g.y == 2 && g.x >= 1 && g.x <= 3);
            } else if (kind_s < 0.80) {
                hit_px = (g.x == 1 || g.x == 3) && (g.y == 1 || g.y == 3) || (g.x == 2 && g.y == 2);
            } else {
                hit_px = (g.x >= 2 && g.x <= 3 && g.y >= 2 && g.y <= 3);
            }
            if (!hit_px) discard;
            float3 mc_snow = float3(0.98, 0.99, 1.0) * light.rgb;
            float ma = i.alpha * 0.95;
            out_col = float4(mc_snow * ma, ma);
        } else {
            float3 core = float3(0.965, 0.975, 0.995);
            float3 edge = float3(0.62, 0.67, 0.77);
            float3 color = lerp(core, edge, saturate(smoothstep(0.35, 1.0, r) * 0.65 + shading));
            color = lerp(color, i.tint.rgb, i.tint.a) * light.rgb;
            color = lerp(color, candle, i.warm * 0.7);
            a = min(1.0, a * (1.0 + i.warm * 0.8));
            out_col = float4(color * a, a);
        }
    }

    return out_col;
}

// Only running drops and beads add up into the field.
SpriteOut fieldVertex(SpriteIn s) {
    [branch] if (s.leaf.x != 0.0 || s.rain.x < 1.5 || s.rain.x > 2.5) {
        return culled();
    }
    return rainVertex(s, float2(float(s.vid & 1), float(s.vid >> 1)));
}

// A running drop or a bead as a smooth bump in the field the glass is drawn from, reaching half as far again as its
// outline: where drops come close, their bumps add up and they run together into one, as water does. The bump is the
// field's first channel, and the bump times how big the drop is, how high the water stands, its second.
float4 fieldFragment(SpriteOut i) : SV_Target {
    if (i.rain.x < 1.5 || i.rain.x > 2.5) discard;
    float2 p = float2(i.coord.x - 0.5, 0.5 - i.coord.y);
    float2 half_ = i.streak * 0.5;
    float span = dot(half_, half_);
    float2 axis = span > 0.0 ? half_ / sqrt(span) : float2(0.0, 1.0);
    float total = 2.0 * sqrt(span);
    float smear = total * i.rain.y;
    int moments = clamp(int(ceil(smear * i.rain.w / 0.75)), 1, 16);
    float bump = 0.0;
    [loop]
    for (int k = 0; k < moments; k++) {
        float back = moments > 1 ? float(k) / float(moments - 1) : 0.0;
        float d = dropDistance(i, p, -half_ + axis * smear * back, axis, total - smear);
        float q = saturate(1.0 - d * d / 2.25);
        bump += q * q;
    }
    bump *= i.alpha / float(moments);
    if (bump < 0.001) discard;
    return float4(bump, bump * i.rain.z * 0.5 / scale, 0.0, 0.0);
}

Texture2D<float2> field : register(t4);

struct GlassOut {
    float4 position : SV_Position;
};

GlassOut glassVertex(uint vid : SV_VertexID) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    GlassOut o;
    o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return o;
}

// The drops on the glass and their beads, drawn from the field they make together as Liquid Glass is drawn: all but
// clear inside, lit along the rim on the side the light comes from and faintly on the other, a glint near the top, a
// faint crescent of light gathered at the foot, and a soft shadow just below.
float4 glassFragment(GlassOut i) : SV_Target {
    // The field at a lone drop's outline: a bump reaches 1.5 times as far, and (1 - 1/1.5^2)^2 is about this.
    const float threshold = 0.3086;
    uint w, h;
    field.GetDimensions(w, h);
    int2 last = int2(w, h) - 1;
    int2 c = int2(i.position.xy);
    float f = field.Load(int3(c, 0)).r;
    // Gradients are taken before any branch.
    float edge = max(fwidth(f), 0.002);
    float above = field.Load(int3(clamp(c - int2(0, max(1, int(2.0 * scale + 0.5))), int2(0, 0), last), 0)).r;
    if (max(f, above) < threshold * 0.55) discard;

    float gl = field.Load(int3(clamp(c - int2(1, 0), int2(0, 0), last), 0)).g;
    float gr = field.Load(int3(clamp(c + int2(1, 0), int2(0, 0), last), 0)).g;
    float gu = field.Load(int3(clamp(c - int2(0, 1), int2(0, 0), last), 0)).g;
    float gd = field.Load(int3(clamp(c + int2(0, 1), int2(0, 0), last), 0)).g;
    // Screen space, y down: the slope points away from the drop's crest, toward its rim.
    float2 slope = -float2(gr - gl, gd - gu) * 0.5 * scale * 1.1;
    float3 n = normalize(float3(slope, 1.0));
    float2 toward = normalize(float2(-0.55, -0.83));
    float tilt = saturate(length(n.xy) / 0.72);
    float side = dot(n.xy, toward) / 0.72;

    float mask = smoothstep(threshold - edge, threshold + edge, f);
    float shadow = smoothstep(threshold * 0.55, threshold * 1.2, above) * (1.0 - mask) * 0.1;
    float rim = smoothstep(0.62, 1.0, tilt);
    float rimLight = rim * (0.1 + 0.6 * pow(saturate(side), 1.5) + 0.3 * pow(saturate(-side), 1.5));
    float3 halfway = normalize(float3(toward * 0.5, 0.87));
    float specular = pow(saturate(dot(n, halfway)), 80.0) * 0.8;
    float crescent = 0.16 * saturate(-side) * smoothstep(0.25, 0.8, tilt) * (1.0 - rim);
    // Its rim bends the darker world around it in, most of all along its foot.
    float shade = 0.04 + 0.32 * rim * rim * (0.6 + 0.4 * saturate(-side));

    float glow = (rimLight + specular + crescent + 0.01) * mask;
    float alpha = shade * mask + shadow;
    return float4(float3(0.95, 0.975, 1.0) * light.rgb * min(glow, 1.0), alpha);
}

struct PileOut {
    float4 position : SV_Position;
    float2 local : TEXCOORD0;
};

PileOut pileVertex(uint vid : SV_VertexID) {
    float2 corner = float2(float(vid & 1), float(vid >> 1));
    float2 p = float2(corner.x * float(columnCount) * columnWidth, lerp(pileBottom, pileTop, corner.y));
    PileOut o;
    o.position = float4((p + origin + shake.xy) / viewSize * 2.0 - 1.0, 0.0, 1.0);
    o.local = p;
    return o;
}

float heightAt(int start, float x) {
    float f = x / columnWidth - 0.5;
    float base = floor(f);
    int i = clamp(int(base), 0, columnCount - 1);
    int j = min(i + 1, columnCount - 1);
    return lerp(heights[start + i], heights[start + j], saturate(f - base));
}

float4 pileFragment(PileOut i) : SV_Target {
    float2 world = i.local + origin;
    [loop]
    for (int k = 0; k < occluderCount; k++) {
        float4 o = occluders[k];
        if (world.x >= o.x && world.x < o.z && world.y >= o.y && world.y < o.w) discard;
    }

    float x = i.local.x;
    // Where along the heap itself: it stays put as the window's left edge is dragged under it. A pile's shake.z is
    // how far along its window the heap has drifted.
    float2 grain = float2(x - shake.z, i.local.y);
    float level = heightAt(heightOffset, x);
    float bed = heightAt(heightOffset + columnCount, x);
    // How much of the heap is leaves, and how much of those petals: snow and leaves fallen together lie mixed.
    float leaves = heightAt(heightOffset + 2 * columnCount, x);
    float petals = heightAt(heightOffset + 3 * columnCount, x);
    // The leaves on top are drawn one by one, the heap under them as a mass with a ragged top; a leaf or two lie on their own.
    if (leaves > 0.0) {
        level -= 2.5 * leaves;
        level += (smoothNoise(grain.x * 0.4) - 0.5) * 2.4 * saturate((level - bed) / 4.0) * leaves;
    }
    float depth = level - i.local.y;
    float coverage = saturate(depth * scale + 0.5)
        * saturate((i.local.y - bed) * scale + 0.5)
        * saturate((level - bed) / 0.75);
    if (coverage <= 0.0) discard;

    float slope = (heightAt(heightOffset, x + 2.0) - heightAt(heightOffset, x - 2.0)) * 0.25;
    float lit = dot(normalize(float2(-slope, 1.0)), normalize(float2(-0.5, 1.0)));

    float3 color = float3(0.0, 0.0, 0.0);
    [branch] if (leaves < 1.0) {
        float3 shadow = lerp(float3(0.72, 0.78, 0.88), shadowTint.rgb, shadowTint.a);
        float3 surface = lerp(float3(0.925, 0.94, 0.965), min(shadowTint.rgb * 1.18, float3(1.0, 1.0, 1.0)), shadowTint.a * 0.2);
        float shade = (1.0 - exp(-depth / 30.0)) * 0.32 + (1.0 - lit) * 0.6 * exp(-depth / 5.0);
        color = lerp(surface, shadow, saturate(shade));
        color = lerp(color, float3(0.975, 0.982, 0.995), exp(-depth * 0.9) * 0.6);
        color += (hash(floor(i.position.xy)) - 0.5) * 0.02;

        float seed = hash(floor(i.position.xy * 0.5) + 31.7);
        if (seed > 0.992) {
            float twinkle = pow(saturate(sin(time * (0.6 + seed * 1.8) + seed * 90.0)), 28.0);
            color = lerp(color, float3(1.0, 1.0, 1.0), twinkle * exp(-depth / 7.0));
        }
    }
    // Where leaves are, a leaf shows where one lies; mostly leaves, the gaps between them are the heap's shadow too.
    float leafy = 0.0;
    [branch] if (leaves > 0.0) {
        float4 fallen = litterAt(grain, petals, leaves);
        leafy = max(fallen.a, smoothstep(0.55, 0.95, leaves));
        // Deeper in the heap the leaves lie in shadow.
        float3 deep = lerp(float3(0.62, 0.54, 0.5), float3(0.8, 0.66, 0.72), petals);
        float3 leaf = lerp(fallen.rgb, fallen.rgb * deep, saturate(1.0 - exp(-depth / 18.0)) * 0.6) * (0.84 + 0.2 * lit);
        color = lerp(color, leaf, leafy);
    }

    // Night dims fallen leaves without draining their colour.
    color *= lerp(light.rgb, lerp(float3(1.0, 1.0, 1.0), light.rgb, 0.4), leafy);
    color = lerp(color, rim.rgb, rim.a * exp(-depth / 2.5) * (1.0 - leafy));
    color = lerp(color, candle, candlelight(world) * (0.35 + 0.65 * exp(-depth / 14.0)) * 0.55);
    return float4(color * coverage, coverage);
}

struct NightOut {
    float4 position : SV_Position;
    float2 world : TEXCOORD0;
};

NightOut nightVertex(uint vid : SV_VertexID) {
    float2 corner = float2(float(vid & 1), float(vid >> 1));
    float2 world = corner * viewSize;
    NightOut o;
    o.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
    o.world = world;
    return o;
}

float4 nightFragment(NightOut i) : SV_Target {
    float g = dynamicGlowAt(i.world);
    float smooth_g = smoothstep(0.0, 1.0, g);
    float dark_a = 0.72 * (1.0 - saturate(smooth_g * 0.94));
    float3 core_tint = lerp(light_color.rgb, float3(1.0, 0.98, 0.94), smoothstep(0.45, 1.0, g) * 0.35);
    float3 warm_glow = core_tint * (g * 0.30 + smooth_g * 0.08);
    float3 dark_col = float3(0.025, 0.022, 0.02) * dark_a;
    float a = saturate(dark_a + g * 0.28);
    return float4(dark_col + warm_glow, a);
}

// The sign being drawn: its stick's foot, its size in points, how far it is turned and the drift's surface it stands in.
cbuffer Placement : register(b1) {
    float2 signAnchor;
    float2 signSize;
    float signAngle;
    float signGround;
};

Texture2D<float4> picture : register(t1);
SamplerState clamped : register(s0);

struct SignOut {
    float4 position : SV_Position;
    float2 uv : TEXCOORD0;
    float2 world : TEXCOORD1;
};

SignOut signVertex(uint vid : SV_VertexID) {
    float2 corner = float2(float(vid & 1), float(vid >> 1));
    float2 local = float2((corner.x - 0.5) * signSize.x, corner.y * signSize.y);
    float c = cos(signAngle);
    float s = sin(signAngle);
    float2 world = signAnchor + float2(local.x * c - local.y * s, local.x * s + local.y * c);
    SignOut o;
    o.position = float4((world + shake.xy) / viewSize * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(corner.x, 1.0 - corner.y);
    o.world = world;
    return o;
}

float4 signFragment(SignOut i) : SV_Target {
    float4 color = picture.Sample(clamped, i.uv);
    // It comes up out of the snow: nothing shows below the drift's surface.
    color *= smoothstep(signGround - 1.0, signGround + 1.0, i.world.y);
    // The moonlight only half dims it, so it stays orange.
    color.rgb *= lerp(float3(1.0, 1.0, 1.0), light.rgb, 0.5);
    color.rgb = lerp(color.rgb, candle * color.a, candlelight(i.world) * 0.3);
    return color;
}

// The pumpkin being drawn: the middle of its bottom, its size in points, where its candle burns and what sets its
// flicker apart from the others'.
cbuffer Pumpkin : register(b2) {
    float2 pumpkinAnchor;
    float2 pumpkinSize;
    float2 pumpkinCandle;
    float pumpkinSeed;
};

Texture2D<float4> shell : register(t2);
Texture2D<float4> face : register(t3);

struct PumpkinOut {
    float4 position : SV_Position;
    float2 uv : TEXCOORD0;
    float2 world : TEXCOORD1;
};

// A quad reaching past the pumpkin on every side but the bottom, for its glow.
PumpkinOut pumpkinVertex(uint vid : SV_VertexID) {
    float2 corner = float2(float(vid & 1), float(vid >> 1));
    float2 uv = float2(lerp(-0.6, 1.6, corner.x), lerp(0.0, 1.8, corner.y));
    float2 world = pumpkinAnchor + (uv - float2(0.5, 0.0)) * pumpkinSize;
    PumpkinOut o;
    o.position = float4((world + shake.xy) / viewSize * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(uv.x, 1.0 - uv.y);
    o.world = world;
    return o;
}

float4 pumpkinFragment(PumpkinOut i) : SV_Target {
    float flame = flicker(pumpkinSeed + 1.0);
    float4 body = shell.Sample(bordered, i.uv);
    float4 fire = face.Sample(bordered, i.uv);
    body.rgb *= lerp(float3(1.0, 1.0, 1.0), light.rgb, 0.5);
    fire.rgb *= 0.8 + 0.25 * flame;
    float4 color = fire + body * (1.0 - fire.a);
    // At night it glows into the dark around it.
    float2 d = (i.world - pumpkinCandle) / (pumpkinSize.x * 0.45);
    float halo = lantern.w * 0.3 * flame * exp(-dot(d, d));
    return color + float4(candle * halo, halo) * (1.0 - color.a);
}
