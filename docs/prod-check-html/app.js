(function () {
  const bar = document.querySelector(".progress > span");
  const railLinks = Array.from(document.querySelectorAll(".rail a"));
  const sections = railLinks
    .map((a) => document.querySelector(a.getAttribute("href")))
    .filter(Boolean);

  function onScroll() {
    const max = document.documentElement.scrollHeight - window.innerHeight;
    const p = max > 0 ? window.scrollY / max : 0;
    if (bar) bar.style.width = Math.round(p * 1000) / 10 + "%";
    let current = sections[0];
    for (const section of sections) {
      if (section.getBoundingClientRect().top < 140) current = section;
    }
    railLinks.forEach((a) => {
      a.classList.toggle("is-active", current && a.getAttribute("href") === "#" + current.id);
    });
  }

  window.addEventListener("scroll", onScroll, { passive: true });
  onScroll();

  document.querySelectorAll(".copy").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const pre = btn.parentElement.querySelector("pre");
      const text = pre ? pre.innerText : "";
      try {
        await navigator.clipboard.writeText(text);
      } catch (err) {
        const area = document.createElement("textarea");
        area.value = text;
        document.body.appendChild(area);
        area.select();
        document.execCommand("copy");
        area.remove();
      }
      const original = btn.textContent;
      btn.classList.add("is-done");
      btn.textContent = btn.dataset.done || "Copied";
      window.setTimeout(() => {
        btn.classList.remove("is-done");
        btn.textContent = original;
      }, 1400);
    });
  });
})();
