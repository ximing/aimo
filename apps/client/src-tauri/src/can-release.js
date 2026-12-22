(() => {
  if (document.readyState !== 'complete') return false;
  if (
    document.querySelector(
      '[role="dialog"], dialog[open], [contenteditable="true"], [data-aimo-busy="true"]'
    )
  )
    return false;
  if (
    [
      ...document.querySelectorAll(
        'textarea, input:not([type=hidden]):not([type=checkbox]):not([type=radio])'
      ),
    ].some((field) => field.value || field.files?.length)
  )
    return false;
  if (location.pathname === '/') return true;
  const form = document.querySelector('section[aria-label="Create new memo"] form');
  if (!form) return false;
  if (form.dataset.aimoBusy === 'false') return true;
  // The previous web release has no busy flag. Only release a pristine composer.
  const files = form.querySelector('button[title*="添加附件"]');
  return (
    !!files &&
    !files.disabled &&
    files.title.includes('(0/9)') &&
    !form.querySelector(
      'textarea:disabled, img, video, audio, [aria-pressed="true"]:not([title^="推荐相关笔记"])'
    )
  );
})();
