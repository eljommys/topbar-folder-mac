// Idioma de la página: el elegido a mano (se recuerda), el de ?lang= o el del navegador.
// Cualquier idioma que no sea español se muestra en inglés.
(function () {
  var root = document.documentElement;
  function set(lang, remember) {
    root.lang = lang;
    document.title = root.getAttribute('data-title-' + lang) || document.title;
    if (remember) { try { localStorage.setItem('lang', lang); } catch (e) {} }
    var buttons = document.querySelectorAll('.idioma button');
    for (var i = 0; i < buttons.length; i++) {
      buttons[i].setAttribute('aria-pressed', buttons[i].getAttribute('data-lang') === lang ? 'true' : 'false');
    }
  }
  if (document.readyState === 'loading') {
    var wanted = null;
    try { wanted = new URLSearchParams(location.search).get('lang') || localStorage.getItem('lang'); } catch (e) {}
    wanted = wanted || (navigator.languages && navigator.languages[0]) || navigator.language || 'es';
    root.lang = /^es/i.test(wanted) ? 'es' : 'en';
    document.addEventListener('DOMContentLoaded', function () {
      set(root.lang, false);
      var buttons = document.querySelectorAll('.idioma button');
      for (var i = 0; i < buttons.length; i++) {
        buttons[i].addEventListener('click', function () { set(this.getAttribute('data-lang'), true); });
      }
    });
  }
})();
