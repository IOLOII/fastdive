/* Runs before the page paints: marks that scripts work, and keeps the light the visitor chose. */
(() => {
  const root = document.documentElement
  root.classList.add('js')
  try { const kept = localStorage.getItem('light'); if (kept) root.dataset.theme = kept } catch {}
})()
