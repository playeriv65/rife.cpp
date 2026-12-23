// The picture between two pictures: between <model.gguf> <first.ppm> <second.ppm> <out.ppm>
// PPM files hold plain RGB; ffmpeg writes them: ffmpeg -i clip.mp4 -frames:v 2 %d.ppm
#include <rife.h>
#include <stdio.h>
#include <stdlib.h>

typedef struct picture {
  int width, height;
  unsigned char* plane[3];  // all red samples, all green ones, all blue ones
} picture;

static void fail(const char* what, const char* why) {
  fprintf(stderr, "%s: %s\n", what, why);
  exit(1);
}

static picture blank(int width, int height) {
  picture p = {width, height, {NULL}};
  for (int c = 0; c < 3; ++c)
    if (!(p.plane[c] = malloc((size_t)width * height))) fail("picture", "out of memory");
  return p;
}

static picture read_ppm(const char* path) {
  int width, height;
  FILE* f = fopen(path, "rb");
  if (!f || fscanf(f, "P6 %d %d 255", &width, &height) != 2 || fgetc(f) == EOF) fail(path, "is not a PPM file with 8 bits");
  picture p = blank(width, height);
  for (int i = 0; i < width * height; ++i)
    for (int c = 0; c < 3; ++c) p.plane[c][i] = (unsigned char)fgetc(f);
  fclose(f);
  return p;
}

static void write_ppm(const char* path, const picture* p) {
  FILE* f = fopen(path, "wb");
  if (!f) fail(path, "cannot be written");
  fprintf(f, "P6\n%d %d\n255\n", p->width, p->height);
  for (int i = 0; i < p->width * p->height; ++i)
    for (int c = 0; c < 3; ++c) fputc(p->plane[c][i], f);
  if (fclose(f)) fail(path, "cannot be written");
}

int main(int argc, char** argv) {
  if (argc != 5) fail("usage", "between <model.gguf> <first.ppm> <second.ppm> <out.ppm>");
  const picture first = read_ppm(argv[2]), second = read_ppm(argv[3]);
  const picture out = blank(first.width, first.height);
  if (second.width != first.width || second.height != first.height) fail(argv[3], "has another size");

  // What all frames have in common: 8 bits, planes R, G, B of the same size
  rife_video video = {0};
  video.width = first.width, video.height = first.height, video.bits = 8, video.rgb = 1;
  rife_options options = {0};
  options.model = argv[1];
  rife* r = rife_open(&options, &video);
  if (!r) fail("rife_open", rife_error());

  rife_frame a = {0}, b = {0};
  rife_output o = {0};
  a.id = 1, b.id = 2, a.full_range = b.full_range = 1;
  for (int c = 0; c < 3; ++c) {
    a.plane[c] = first.plane[c], b.plane[c] = second.plane[c], o.plane[c] = out.plane[c];
    a.stride[c] = b.stride[c] = o.stride[c] = video.width;
  }
  if (rife_interpolate(r, &a, &b, 0.5f, rife_levels(r) - 1, &o)) fail("rife_interpolate", rife_error());
  rife_close(r);
  write_ppm(argv[4], &out);
  return 0;
}
