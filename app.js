let count = 0;
document.getElementById('btn')?.addEventListener('click', () => {
  count += 1;
  const el = document.getElementById('status');
  if (el) el.textContent = `Kliknięć: ${count}`;
});
