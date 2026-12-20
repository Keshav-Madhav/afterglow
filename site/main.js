// The only script on the page. The pictures that move (the hero, the light to try, the lock screen, the download card)
// rest while they're off screen, as Afterglow itself does when there's nothing to show; the trailer's button is below.
if ('IntersectionObserver' in window) {
  const io = new IntersectionObserver(entries => {
    for (const e of entries) e.target.classList.toggle('paused', !e.isIntersecting);
  }, { rootMargin: '80px' });
  for (const el of document.querySelectorAll('.hero, .demo, .lock-band, .get-card')) io.observe(el);
}

// The trailer: our button over the poster until it's clicked, then the browser's own controls, with sound. Nothing
// plays by itself. When it ends it goes back to the poster and the button.
const film = document.getElementById('film'), filmPlay = document.querySelector('.film-play');
if (film && filmPlay) {
  const box = film.parentElement;
  const rest = () => { box.classList.remove('is-on'); filmPlay.inert = false; film.controls = false; };
  rest(); filmPlay.hidden = false;
  filmPlay.addEventListener('click', () => {
    box.classList.add('is-on'); filmPlay.inert = true; film.controls = true; film.muted = false;
    film.play().catch(() => {});                                       // (if it can't start, the controls are there to try again)
    film.focus({ preventScroll: true });                               // the keyboard now drives the video
  });
  film.addEventListener('ended', () => {
    const had = box.contains(document.activeElement);
    if (document.fullscreenElement === film) document.exitFullscreen().catch(() => {});
    film.load(); rest();                                               // back to the poster
    if (had) filmPlay.focus({ preventScroll: true });
  });
}
