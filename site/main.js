// The only script on the page: the pictures that move (the hero, the light to try, the lock screen, the download card)
// rest while they're off screen, as Afterglow itself does when there's nothing to show.
if ('IntersectionObserver' in window) {
  const io = new IntersectionObserver(entries => {
    for (const e of entries) e.target.classList.toggle('paused', !e.isIntersecting);
  }, { rootMargin: '80px' });
  for (const el of document.querySelectorAll('.hero, .demo, .lock-band, .get-card')) io.observe(el);
}
