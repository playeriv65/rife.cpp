// The new frame put together from pieces of the two frames of the film: the next frame falls apart into tiles, and tiles of both fly along the motion that the network
// found to their places in the middle. Their ways are drawn AWAY times as long as they are. WebGL 2, one instance per tile
const GRID = [64, 40] as const; // places of tiles.bin, over the whole picture
const WIDTH = 2368; // of the picture that its numbers mean, 2 px each
const AWAY = 3.2;
export const SECONDS = 2.8;

const VERTEX = `#version 300 es
in vec2 corner; in vec4 tile; in vec3 more;
uniform vec2 size; uniform float cell, time; uniform bool falling;
out vec2 at; flat out vec2 centre; flat out float source, light, seen, raised;
void main() {
  float begin = 0.5 + 0.7 * more.y, u = clamp((time - begin) / 0.9, 0.0, 1.0), e = u * u * (3.0 - 2.0 * u);
  float gap = mix(1.0, 0.86, smoothstep(0.0, 0.5, time)) + 0.15 * smoothstep(2.1, 2.5, time);
  vec2 place = tile.xy; float scale = min(gap, 1.0);
  if (falling) {
    centre = place; source = 1.0; raised = 0.0;
    light = mix(1.0, 0.5, smoothstep(0.0, 0.5, time)); seen = 1.0 - smoothstep(0.0, 0.3, u);
  } else {
    centre = place + tile.zw; source = more.x; place += tile.zw * ${AWAY} * (1.0 - e);
    raised = sin(3.14159 * u) * min(1.0, length(tile.zw) / cell); scale = gap * (1.0 + 0.15 * raised);
    light = 1.0; seen = smoothstep(0.0, 0.25, u);
  }
  at = corner * 0.5 * cell * 1.5 / scale;
  vec2 p = place + corner * 0.5 * cell * 1.5; gl_Position = vec4(2.0 * p.x / size.x, 1.0 - 2.0 * p.y / size.y, 0, 1);
}`;
const FRAGMENT = `#version 300 es
precision highp float;
in vec2 at; flat in vec2 centre; flat in float source, light, seen, raised;
uniform sampler2D first, next; uniform vec2 shown; uniform float cell; out vec4 colour;
void main() {
  float d = max(abs(at.x), abs(at.y)) - 0.5 * cell, inside = 1.0 - smoothstep(-0.25, 0.75, d);
  vec2 uv = (centre + clamp(at, -0.5 * cell, 0.5 * cell)) / shown + vec2(0.5, 0.0);
  vec3 c = source < 0.5 ? texture(first, uv).rgb : texture(next, uv).rgb;
  float shadow = 0.5 * raised * (1.0 - smoothstep(0.0, 0.25 * cell, d));
  colour = vec4(c * light * inside, max(inside, shadow)) * seen;
}`;

export class Tiles {
  readonly canvas = document.createElement('canvas');
  private readonly gl = this.canvas.getContext('webgl2', { alpha: true, antialias: false })!;
  private readonly program = this.gl.createProgram();
  private readonly buffer = this.gl.createBuffer();
  private count = 0;

  static async load(address: string, first: HTMLImageElement, next: HTMLImageElement) {
    const [data] = await Promise.all([fetch(address).then((r) => r.arrayBuffer()), first.decode(), next.decode()]);
    return new Tiles(new Int8Array(data), [first, next]);
  }
  private constructor(
    private readonly ways: Int8Array,
    private readonly images: HTMLImageElement[],
  ) {
    const { gl, program } = this;
    if (!gl) throw new Error('no WebGL 2');
    for (const [type, text] of [
      [gl.VERTEX_SHADER, VERTEX],
      [gl.FRAGMENT_SHADER, FRAGMENT],
    ] as const) {
      const shader = gl.createShader(type)!;
      gl.shaderSource(shader, text);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    }
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error('the tiles do not link');
    gl.useProgram(program);
    images.forEach((image, i) => {
      gl.activeTexture(gl.TEXTURE0 + i);
      gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, image);
      gl.generateMipmap(gl.TEXTURE_2D);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      gl.uniform1i(gl.getUniformLocation(program, i ? 'next' : 'first'), i);
    });
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
    const corner = gl.getAttribLocation(program, 'corner');
    gl.enableVertexAttribArray(corner);
    gl.vertexAttribPointer(corner, 2, gl.FLOAT, false, 0, 0);
    gl.bindBuffer(gl.ARRAY_BUFFER, this.buffer);
    for (const [name, numbers, offset] of [
      ['tile', 4, 0],
      ['more', 3, 16],
    ] as const) {
      const place = gl.getAttribLocation(program, name);
      gl.enableVertexAttribArray(place);
      gl.vertexAttribPointer(place, numbers, gl.FLOAT, false, 28, offset);
      gl.vertexAttribDivisor(place, 1);
    }
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  }

  // For the size that the pictures have now: they fill it, cut at both sides or below
  fit() {
    const { gl, canvas, program } = this;
    const [width, height] = [canvas.clientWidth, canvas.clientHeight];
    const dense = Math.min(devicePixelRatio, 2);
    [canvas.width, canvas.height] = [Math.round(width * dense), Math.round(height * dense)];
    gl.viewport(0, 0, canvas.width, canvas.height);
    const { naturalWidth, naturalHeight } = this.images[0]!;
    const large = Math.max(width / naturalWidth, height / naturalHeight);
    const shown = [naturalWidth * large, naturalHeight * large] as const;
    const across = width < 600 ? 24 : 48;
    const cell = width / across;
    const all: { way: number; numbers: number[] }[] = [];
    for (let j = 0; j * cell < height; j++)
      for (let i = 0; i < across; i++) {
        // from the middle of the upper edge of the picture
        const [x, y] = [(i + 0.5) * cell - width / 2, (j + 0.5) * cell];
        const column = Math.min(GRID[0] - 1, Math.floor((x / shown[0] + 0.5) * GRID[0]));
        const row = Math.min(GRID[1] - 1, Math.floor((y / shown[1]) * GRID[1]));
        const next = (i + j) % 2;
        const at = 4 * (row * GRID[0] + column) + 2 * next;
        const [u, v] = [0, 1].map((n) => (this.ways[at + n]! * 2 * shown[0]) / WIDTH) as [number, number];
        all.push({ way: Math.hypot(u, v), numbers: [x, y, u, v, next, i / across, 0] });
      }
    all.sort((a, b) => b.way - a.way); // what hardly moves lies on top
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(all.flatMap(({ numbers }) => numbers)), gl.STATIC_DRAW);
    this.count = all.length;
    gl.uniform2f(gl.getUniformLocation(program, 'size'), width, height);
    gl.uniform2f(gl.getUniformLocation(program, 'shown'), ...shown);
    gl.uniform1f(gl.getUniformLocation(program, 'cell'), cell);
  }

  draw(time: number) {
    const { gl, program } = this;
    gl.clearColor(0.055, 0.055, 0.055, 1);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.uniform1f(gl.getUniformLocation(program, 'time'), time);
    for (const falling of [1, 0]) {
      gl.uniform1i(gl.getUniformLocation(program, 'falling'), falling);
      gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, this.count);
    }
    this.canvas.style.opacity = `${Math.min(1, (SECONDS - time) / 0.5)}`;
  }
}
