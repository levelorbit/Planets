(() => {
  const keys = [...document.querySelectorAll(".key")]
  const motion = matchMedia("(prefers-reduced-motion: reduce)")
  const surface = document.createElement("canvas")
  const gl = surface.getContext("webgl2", {alpha:true, antialias:true})
  if (!gl) return

  const pitch = .35, faceZ = .276, eta = .74
  const vertex = `#version 300 es
    layout(location=0) in vec3 position;
    layout(location=1) in vec3 normal;
    uniform mat3 view;
    out vec3 p;
    out vec3 n;
    void main() {
      n = normal;
      p = position;
      vec3 eye = view * p;
      gl_Position = vec4(eye.xy * .965 + vec2(0, .035), -.6 * eye.z, 1.);
    }`

  const fragment = `#version 300 es
    precision highp float;
    precision highp int;
    precision highp sampler3D;
    uniform mat3 view;
    uniform vec3 axis;
    uniform vec3 center;
    uniform float radius;
    uniform int key;
    uniform sampler2D marks;
    uniform vec3 source;
    uniform vec2 up;
    uniform float activeKey;
    uniform sampler3D grain;
    uniform vec3 hue;
    uniform float lit;
    in vec3 p;
    in vec3 n;
    out vec4 color;
    vec3 light;
    const vec3 smoke = vec3(.38, .45, .52);
    float noise3(vec3 v) {
      return texture(grain, v / 64.).r;
    }
    float clouds(vec3 v) {
      float f = 0.;
      float amp = .52;
      for(int i = 0; i < 5; i++) {
        f += amp * noise3(v);
        v = v.yzx * 2.13 + vec3(7.7, 3.4, 1.);
        amp *= .5;
      }
      return f;
    }
    float fleck(vec2 coord) {
      return fract(52.982 * fract(dot(coord, vec2(.06711, .005837)))) - .5;
    }
    float softShadow(vec3 at, float r) {
      float t = max(0., dot(-at, light));
      float dist = length(at + t * light);
      return (1. - smoothstep(r * .83, r * 1.08 + t * .32, dist)) * smoothstep(0., .3, t);
    }
    float strip(float x, float width) {
      return exp(-x * x / (width * width));
    }
    vec3 mercury(vec3 v) {
      float shade = .39 + .39 * clouds(v * 7.);
      for(int i = 0; i < 3; i++) {
        vec3 q = v * (3. + float(i*i)*3.);
        vec3 tile = floor(q);
        vec3 delta = fract(q) - .5;
        float r = .16 + .30 * noise3(tile + .5);
        float d = length(delta) / r;
        shade += (.25 * strip(d - .91, .16) - (.27 + dot(delta, light)) * (1. - smoothstep(.56, .91, d))) / (1. + float(i)*.45);
      }
      return shade * vec3(1., .965, .985);
    }
    vec3 stone(vec3 v) {
      float f = clouds(3.2 * v + float(key));
      float detail = clouds(v * 18.);
      float lat = v.y - .14 * v.x;
      if (key == 1) return mercury(v);
      if (key == 2) {
        float plume = clouds(v * vec3(3., 12., 3.) + f * 5.);
        return mix(vec3(.83,.19,.035), vec3(1.,.86,.46), smoothstep(.29,.69,plume));
      }
      if (key == 3) {
        vec2 map = clamp((v.xy * vec2(1.,-1.) + .045 * (detail - .5)) * .5 + .5, .001, .999);
        float land = textureLod(marks, vec2(.75 + .25 * map.x, .25 * map.y), .7).a;
        vec3 earth = mix(vec3(.025,.25,.69), vec3(.02,.69,.88), f);
        earth = mix(earth, mix(vec3(.08,.46,.20), vec3(.85,.87,.41), smoothstep(.29,.69,f)), land);
        float cloud = clouds(v * vec3(7.,15.,7.) + 4. * f);
        return mix(earth, vec3(1.), max(.93 * smoothstep(.57,.72,cloud), smoothstep(.95,.995, abs(v.y))));
      }
      if (key == 4) {
        float canyon = strip(lat + .15 - .39 * (detail-.5), .075);
        vec3 rust = mix(vec3(.54,.075,.035),vec3(1.,.51,.23),smoothstep(.2,.8,f+.37*(detail-.5)));
        return mix(rust * (1.-.49*canyon), vec3(1.,.9,.8), smoothstep(.75,.85,lat+.15*detail));
      }
      if (key == 9) {
        float shore = clouds(v * 4.2 + 2. * f) + .15 * (detail - .5);
        return mix(mix(vec3(.04,.2,.92),vec3(.1,.72,1.),f),mix(vec3(.5,.14,.9),vec3(.95,.4,.96),detail),smoothstep(.53,.59,shore));
      }
      float warp = (f - .5) * .28 + (detail - .5) * .08;
      float track = lat + warp;
      float band = noise3(vec3(4.,track * 14.,1.)) * .65 + noise3(vec3(6.,track * 33.,3.)) * .35;
      if (key == 5) {
        float storm = length((vec2(v.x,lat) - vec2(.28,-.43)) * vec2(3.4,6.6)) + warp * 1.6;
        vec3 stripes = mix(vec3(.64,.26,.12), vec3(1.,.91,.73),smoothstep(.18,.69,band + .15 * cos(track * 14.)));
        stripes += .14 * strip(storm - 1.,.22);
        return mix(vec3(.83,.26,.105),stripes,smoothstep(.57,1.,storm));
      }
      if (key == 6) return mix(vec3(.23,.36,.55),vec3(.98,.85,.67),band);
      if (key == 7) return mix(vec3(.045,.6,.7),vec3(.69,1.,.96),.28 + .24*band + .28*lat);
      return mix(vec3(.025,.095,.56),vec3(.23,.72,1.),smoothstep(.22,.91,band + .43*(f-.5)));
    }
    vec3 planet(vec3 local, vec3 ray) {
      vec3 albedo = stone(local);
      float sun = dot(local, light);
      float diffuse = pow(smoothstep(-.005,.97,sun), .72);
      float edge = pow(1. - clamp(dot(local,-ray),0.,1.), 3.);
      vec3 result = albedo * (.136 + .87 * diffuse + .3 * lit);
      result += (.05 + .35 * edge) * smoke;
      result += edge * (.24 + .42 * diffuse) * albedo;
      if (key == 6 && abs(dot(axis,light)) > .001) {
        float t = -dot(local * radius, axis) / dot(axis, light);
        float d = length(local * radius + light * t) / .81;
        float shadow = smoothstep(.5,.57,d) * (1.-smoothstep(.72,.79,d));
        if (t > 0.) result *= 1. - .48 * shadow;
      }
      float spot = max(0., dot(local, normalize(light - ray)));
      return result + .082 * pow(spot, 24.) + .026 * fleck(gl_FragCoord.xy);
    }

    float boundary(vec2 xy) {
      vec2 q = abs(xy) - .414;
      return length(max(q,0.)) + min(max(q.x,q.y),0.) + .414;
    }

    vec3 chamber(vec3 origin, vec3 ray) {
      vec3 back = origin - ray * ((origin.z + .54) / ray.z);
      float glow = strip(length(back.xy - .22 * light.xy), .62);
      vec3 room = smoke * (.14 + .26 * glow);
      room *= 1. - .89 * softShadow(back,radius);
      vec2 reflection = (back.xy + vec2(0.,radius + .035)) / vec2(radius,.084);
      float echo = strip(length(reflection),.8);
      room += mix(smoke,hue,.8) * .32 * echo * (.86 + dot(reflection,light.xy) * .52);
      room += hue * (.22 + .72 * lit) * strip(length(back.xy),.55);
      return room;
    }

    vec3 interior(vec3 origin, vec3 ray) {
      float nearest = -dot(origin, ray);
      vec3 offset = origin + nearest * ray;
      float d = length(offset);
      float chord = sqrt(max(0., radius * radius - d * d));
      float hit = nearest - chord;
      float edge = max(.001, fwidth(d) * .55);
      vec3 inside = chamber(origin, ray);
      if (d < radius + edge) {
        vec3 normal = normalize(origin + hit * ray);
        inside = mix(inside, planet(normal,ray), 1. - smoothstep(radius-edge,radius+edge,d));
      }
      if (key == 6 || key == 7) {
        float t = -dot(origin,axis) / dot(ray,axis);
        vec3 point = origin + t * ray;
        float r = length(point) / .81;
        float aa = clamp(fwidth(r) * .53, .001, .016);
        float band = smoothstep(.527-aa,.527+aa,r) - smoothstep(.743-aa,.743+aa,r);
        band *= 1. - smoothstep(.66-aa,.66+aa,r) + smoothstep(.69-aa,.69+aa,r);
        if (key == 7) band = smoothstep(.57-aa,.57+aa,r) - smoothstep(.61-aa,.61+aa,r);
        float shine = .58 + .11 * sin(r * 156.) + .12 * cos(r * 53.);
        vec3 rings = vec3(.94,.91,.85) * shine * (1. - .68 * softShadow(point,radius));
        if (t < hit || d > radius) inside = mix(inside,rings,band);
      }
      float luminance = dot(inside,vec3(.2126,.7152,.0722));
      float wake = max(activeKey,lit);
      return mix(vec3(luminance) * vec3(.93,.99,1.), inside, 1. + .1 * wake) * (.98 + .1 * wake);
    }

    vec3 crystal(vec3 N, vec3 eye) {
      float dist = boundary(p.xy);
      float depth = smoothstep(-.25,.25,p.z);
      float diffuse = max(0.,dot(N,light));
      float fresnel = pow(1. - clamp(dot(N,eye),0.,1.), 3.);
      vec3 glass = smoke * (.14 + .19 * depth + .24 * diffuse + .12 * fresnel);
      glass *= .82 + .53 * depth;
      glass += smoke * .12 * strip(p.z + .21,.058);
      float glint = max(0.,dot(reflect(-eye,N), light));
      vec3 sky = vec3(.83,.91,1.);
      glass += sky * (.35 * pow(glint,40.) + .12 * pow(glint,9.));
      vec2 outer = p.xy - clamp(p.xy,-.414,.414);
      float side = dot(outer,light.xy) / max(.001,length(outer));
      float lip = strip(dist-.801,.017) * (.24 + .53 * max(0.,side));
      glass += (sky + .65 * hue * lit) * lip;
      if (p.z > .18 && dist < .80) {
        vec3 front = p + eye * ((${faceZ} - p.z) / eye.z);
        vec3 ray = refract(-eye, vec3(0.,0.,1.), ${eta});
        vec3 box = interior(front - center, ray);
        float edge = smoothstep(.52,.8,dist);
        box = mix(box, smoke * (.17 - .13 * side), edge);
        vec3 lens = normalize(vec3(.29 * front.xy,1.));
        vec3 reflection = view * reflect(-eye,lens);
        vec2 delta = reflection.xy * (source.z / max(.12, reflection.z)) - source.xy;
        float falloff = dot(delta, vec2(up.y,-up.x)) / .74;
        float pane = dot(delta,up) + .21 - .09 * falloff * falloff;
        float sheen = smoothstep(-.02,.024,pane) * strip(pane,.36) * strip(falloff,.95);
        box += sky * (.015 + .092 * sheen + .052 * strip(length(delta),.27));
        glass = mix(glass,box,1. - smoothstep(.755,.797,dist));
      }
      if (p.z > .18 && p.x < -.265 && p.y > .265) {
        vec2 uv = clamp((vec2(p.x, -p.y) + vec2(.742, .746)) / .431, .08, .92);
        vec2 stamp = (uv + vec2((key-1)%3, (key-1)/3)) / 4.;
        float digit = textureLod(marks, stamp, 1.7).a;
        float bevel = textureLod(marks, stamp - vec2(.0016, .003), 1.7).a;
        glass = mix(glass - .08 * bevel, vec3(.94,.99,1.), digit);
      }
      return glass;
    }
    void main() {
      vec3 eye = transpose(view) * vec3(0.,0.,1.);
      light = normalize(transpose(view) * source);
      color = vec4(crystal(normalize(n),eye), 1.);
    }`

  function program() {
    const program = gl.createProgram()
    for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
      const shader = gl.createShader(type)
      gl.shaderSource(shader, source)
      gl.compileShader(shader)
      gl.attachShader(program, shader)
      gl.deleteShader(shader)
    }
    gl.linkProgram(program)
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
      throw new Error(gl.getAttachedShaders(program).map(s => gl.getShaderInfoLog(s)).join("\n") + gl.getProgramInfoLog(program))
    }
    gl.useProgram(program)
    return name => gl.getUniformLocation(program, name)
  }

  function mesh(rows, segments, vertexAt) {
    const vertices = []
    const indices = []
    for (let row = 0; row <= rows; row++) {
      for (let i = 0; i <= segments; i++) {
        const index = vertices.length / 6
        vertices.push(...vertexAt(row, i))
        if (row && i) {
          const prior = index - segments - 1
          indices.push(prior - 1, index - 1, index, prior - 1, index, prior)
        }
      }
    }
    const vao = gl.createVertexArray()
    gl.bindVertexArray(vao)
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer())
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(vertices), gl.STATIC_DRAW)
    for (let index = 0; index < 2; index++) {
      gl.enableVertexAttribArray(index)
      gl.vertexAttribPointer(index, 3, gl.FLOAT, false, 24, 12 * index)
    }
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer())
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(indices), gl.STATIC_DRAW)
    return () => {
      gl.bindVertexArray(vao)
      gl.drawElements(gl.TRIANGLES, indices.length, gl.UNSIGNED_SHORT, 0)
    }
  }

  function keycap() {
    const profile = [
      [.855, -.32, 0.420, -1], [.907, -.31, 0.470, -.8], [.944, -.28, 0.504, -.52],
      [.958, -.24, 0.520, -.24], [.962, -.20, 0.526, .02], [.93, .10, 0.514, .15],
      [.916, .153, 0.502, .28], [.897, .20, 0.488, .46], [.87, .24, 0.462, .68],
      [.83, .27, 0.432, .86], [.785, .287, 0.410, .968], [.74, .292, 0.384, 1],
      [.66, .273, 0.360, 1], [.46, .232, 0.252, 1], [.001, .20, 0.001, 1]
    ]
    return mesh(profile.length - 1, 68, (row, i) => {
      const [width, z, r, nz] = profile[row]
      const corner = Math.floor(i / 17)
      const angle = (corner + i % 17 / 16) * Math.PI / 2
      const x = Math.cos(angle), y = Math.sin(angle)
      const cx = corner % 4 === 1 || corner % 4 === 2 ? -1 : 1
      const cy = corner % 4 < 2 ? 1 : -1
      const slope = nz === 1 ? (row - profile.length + 1) * .034 : Math.sqrt(1 - nz * nz)
      return [(width-r)*cx + r*x, (width-r)*cy + r*y, z, slope*x, slope*y, nz]
    })
  }

  function textures(uniform) {
    const atlas = document.createElement("canvas")
    atlas.width = atlas.height = 1024
    const ctx = atlas.getContext("2d")
    ctx.fillStyle = "#fff"
    ctx.font = "bold 194px Arial"
    ctx.textAlign = "center"
    for (let i = 0; i < 9; i++) {
      ctx.fillText(String(i+1), (i%3)*256 + 128, Math.floor(i/3)*256 + 196)
    }
    ctx.translate(768, 0)
    ctx.fill(new Path2D("M20 17L65 3 133 10 119 27 94 27 90 40 122 39 134 63 102 83 92 96 87 88 71 91 75 110 107 125 126 116 159 131 166 144 190 152 175 180 158 186 147 207 128 218 124 241 115 225 119 184 102 166 100 145 109 134 76 121 51 98 33 67 18 61ZM139 9L189 5 173 35 149 45 144 32ZM229 86L254 80 264 155 246 140 226 142 212 121 215 104ZM218 58L240 34 251 69 230 75Z"))
    gl.activeTexture(gl.TEXTURE0)
    gl.bindTexture(gl.TEXTURE_2D, gl.createTexture())
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, atlas)
    gl.generateMipmap(gl.TEXTURE_2D)
    gl.uniform1i(uniform("marks"), 0)
    let seed = 41
    const field = new Uint8Array(64 ** 3)
    for (let i = 0; i < field.length; i++) {
      seed = Math.imul(1664525, seed) + 1013904223 | 0
      field[i] = seed >>> 24
    }
    gl.activeTexture(gl.TEXTURE1)
    gl.bindTexture(gl.TEXTURE_3D, gl.createTexture())
    gl.texImage3D(gl.TEXTURE_3D, 0, gl.R8, 64, 64, 64, 0, gl.RED, gl.UNSIGNED_BYTE, field)
    gl.texParameteri(gl.TEXTURE_3D, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
    gl.uniform1i(uniform("grain"), 1)
  }

  function rotation(x, y, z = 0) {
    const a = Math.cos(x), b = Math.sin(x), c = Math.cos(y), d = Math.sin(y)
    const e = Math.cos(z), f = Math.sin(z)
    return [e*c, f*c, -d, e*d*b-f*a, f*d*b+e*a, c*b, e*d*a+f*b, f*d*a-e*b, c*a]
  }

  function renderer() {
    surface.width = surface.height = Math.min(320, Math.max(208, Math.round(160 * devicePixelRatio)))
    gl.viewport(0, 0, surface.width, surface.height)
    gl.enable(gl.DEPTH_TEST)
    const uniform = program()
    textures(uniform)
    const cap = keycap()
    const key = uniform("key"), view = uniform("view")
    const radius = uniform("radius"), axis = uniform("axis")
    const source = uniform("source"), up = uniform("up"), activeKey = uniform("activeKey")
    const hue = uniform("hue"), lit = uniform("lit")
    const depth = .87
    const refraction = Math.asin(Math.sin(pitch) * eta)
    gl.uniform3f(uniform("center"), 0, depth * Math.tan(refraction), faceZ - depth)
    return ({ctx, number, x, y, lamp, vertical, strength, color, glow}) => {
      const ring = number === 6 || number === 7
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT)
      gl.uniform1i(key, number)
      gl.uniform3fv(source, lamp)
      gl.uniform2fv(up, vertical)
      gl.uniform1f(activeKey, strength)
      gl.uniform3fv(hue, color)
      gl.uniform1f(lit, glow)
      gl.uniformMatrix3fv(view, false, rotation(-pitch + y, x))
      gl.uniform1f(radius, ring ? .37 : .43)
      if (ring) gl.uniform3fv(axis, rotation(-.925, 0, number === 6 ? .45 : -1.32).slice(6))
      cap()
      ctx.globalCompositeOperation = "copy"
      ctx.drawImage(surface, 0, 0)
    }
  }

  const states = keys.map((button, index) => {
    const canvas = document.createElement("canvas")
    const tint = parseInt(button.style.getPropertyValue("--color").trim().slice(1), 16)
    const color = [tint >> 16, tint >> 8 & 255, tint & 255].map(channel => channel / 255)
    return {button, number:index+1, ctx:canvas.getContext("2d"), x:0, y:0, targetX:0, targetY:0, hover:false, strength:0, color, glow:0, pulse:0}
  })

  const relight = new Set()
  function positionLight() {
    const poses = keys.map(anchor)
    const left = Math.min(...poses.map(p => p.x))
    const top = Math.min(...poses.map(p => p.y))
    const width = Math.max(...poses.map(p => p.x)) - left || 1
    for (const [i, pose] of poses.entries()) {
      const dx = .37 - (pose.x - left) / width
      const dy = .42 + (pose.y - top) / width
      const c = Math.cos(pose.angle), s = Math.sin(pose.angle)
      const state = states[i]
      const lamp = [c * dx - s * dy, s * dx + c * dy, .315]
      if (!state.lamp || Math.hypot(lamp[0] - state.lamp[0], lamp[1] - state.lamp[1], s + state.vertical[0]) > .001) {
        state.vertical = [-s, c]
        state.lamp = lamp
        relight.add(state)
        const shadow = 9 / Math.hypot(dx, dy)
        state.button.style.setProperty("--shadow-x", -lamp[0] * shadow + "px")
        state.button.style.setProperty("--shadow-y", lamp[1] * shadow + "px")
      }
    }
  }

  let draw, frame, last, layout
  function animate(now) {
    frame = 0
    const dt = Math.min(75, now - last || 16)
    last = now
    if (layout) {
      positionLight()
      layout = keys[0].getAnimations().some(animation => animation.playState === "running")
      if (layout) schedule()
    }
    for (const state of states) {
      const pressed = state.button.classList.contains("down")
      const x = motion.matches ? 0 : state.targetX
      const y = motion.matches ? 0 : state.targetY + (pressed ? .085 : 0)
      const strength = pressed || state.hover ? 1 : 0
      const glow = pressed || now < state.pulse ? 1 : 0
      if (x === state.x && y === state.y && strength === state.strength && glow === state.glow) continue
      const blend = motion.matches ? 1 : 1 - Math.exp(-dt / (pressed ? 32 : 70))
      state.x += (x - state.x) * blend
      state.y += (y - state.y) * blend
      state.strength += (strength - state.strength) * blend
      state.glow = pressed ? 1 : state.glow + (glow - state.glow) * (1 - Math.exp(-dt / (glow ? 26 : 50)))
      if (Math.hypot(x - state.x, y - state.y, strength - state.strength, glow - state.glow) < .003) {
        state.x = x
        state.y = y
        state.strength = strength
        state.glow = glow
      } else schedule()
      relight.delete(state)
      draw(state)
      state.button.style.setProperty("--glow", state.glow.toFixed(3))
    }
    let budget = motion.matches ? states.length : 2
    for (const state of relight) {
      relight.delete(state)
      draw(state)
      if (--budget === 0) break
    }
    if (relight.size) schedule()
  }
  function schedule() {
    if (!frame && !gl.isContextLost()) frame = requestAnimationFrame(animate)
  }
  function init() {
    draw = renderer()
    positionLight()
    relight.clear()
    for (const state of states) {
      const canvas = state.ctx.canvas
      canvas.width = canvas.height = surface.width
      draw(state)
      state.button.style.setProperty("--glow", state.glow.toFixed(3))
      if (!canvas.isConnected) state.button.replaceChildren(canvas)
    }
  }
  surface.addEventListener("webglcontextlost", event => {
    event.preventDefault()
    cancelAnimationFrame(frame)
    frame = 0
  })
  surface.addEventListener("webglcontextrestored", () => {
    init()
    schedule()
  })
  init()
  let visits = 0
  try {
    visits = Number(localStorage.getItem("planets.visits")) || 0
    localStorage.setItem("planets.visits", Math.min(visits + 1, 4))
  } catch {}
  const pace = motion.matches ? 0 : 1 - visits / 4
  if (pace > 0) states.forEach((state, index) => setTimeout(() => {
    state.pulse = performance.now() + 90 * pace
    schedule()
  }, (500 + index * 78) * pace))
  const resize = new ResizeObserver(() => {
    layout = true
    schedule()
  })
  resize.observe(keys[0].parentElement)
  const press = new MutationObserver(schedule)
  for (const state of states) {
    press.observe(state.button, {attributes:true, attributeFilter:["class"]})
    const {button} = state
    button.addEventListener("pointermove", event => {
      if (event.pointerType === "touch" || event.buttons || motion.matches) return
      state.hover = true
      state.targetX = (event.offsetX / button.offsetWidth - .5) * .40
      state.targetY = (event.offsetY / button.offsetHeight - .5) * .32
      schedule()
    })
    button.addEventListener("pointerleave", () => {
      state.hover = false
      state.targetX = state.targetY = 0
      schedule()
    })
  }
  motion.addEventListener("change", () => {
    for (const state of states) {
      state.hover = false
      state.targetX = state.targetY = 0
    }
    schedule()
  })
})()
