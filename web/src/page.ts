// Videos of other people's pages

// The one that people look at: the largest that has a picture, also inside of the components of the page
export function largest(root: Document | ShadowRoot): HTMLVideoElement | undefined {
  const videos: HTMLVideoElement[] = [...root.querySelectorAll('video')];
  for (const element of root.querySelectorAll('*')) {
    const inner = element.shadowRoot && largest(element.shadowRoot);
    if (inner) videos.push(inner);
  }
  const area = (v: HTMLVideoElement) => (v.videoWidth ? v.offsetWidth * v.offsetHeight : 0);
  return videos.filter(area).sort((a, b) => area(b) - area(a))[0];
}

// Why the pixels of a video cannot be read, if so. Protected videos stay as they are
export function readable(video: HTMLVideoElement): string | undefined {
  if (video.mediaKeys) return 'This video is protected';
  const probe = new OffscreenCanvas(1, 1).getContext('2d')!;
  try {
    probe.drawImage(video, 0, 0, 1, 1);
    probe.getImageData(0, 0, 1, 1);
  } catch {
    return 'The site does not let other programs read this video';
  }
  return undefined;
}
