import gsap from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';
import Lenis from 'lenis';

gsap.registerPlugin(ScrollTrigger);
export { gsap, ScrollTrigger };
export const reduce = matchMedia('(prefers-reduced-motion: reduce)');
export const softReveal = { duration: 0.65, ease: 'power3.out', stagger: 0.065 };
export const stamp = { duration: 0.42, ease: 'back.out(1.7)' };
export const flowTrace = { duration: 0.58, ease: 'power2.inOut' };
export const dialSpring = { duration: 0.46, ease: 'elastic.out(1, 0.62)' };
export const odometer = { duration: 0.72, ease: 'power2.out' };

export function registerMotionContext(scope: Element, setup: () => void | (() => void)) {
  const media = gsap.matchMedia();
  media.add('(prefers-reduced-motion: no-preference)', () => {
    const ctx = gsap.context(setup, scope);
    return () => ctx.revert();
  });
  window.addEventListener(
    'pagehide',
    (event) => {
      if (!event.persisted) media.revert();
    },
    { once: true },
  );
  return media;
}
export function initMotion() {
  const media = registerMotionContext(document.body, () => {
    for (const block of document.querySelectorAll('[data-reveal]')) {
      gsap.from(block.children, {
        y: 26,
        opacity: 0,
        ...softReveal,
        scrollTrigger: { trigger: block, start: 'top 95%', once: true },
      });
    }
    for (const el of document.querySelectorAll<HTMLElement>('[data-choreo="rise"]')) {
      gsap.from(el, {
        y: 34,
        scale: 0.97,
        opacity: 0,
        duration: 0.72,
        ease: 'power3.out',
        clearProps: 'transform,opacity',
        scrollTrigger: { trigger: el, start: 'top 90%', once: true },
      });
    }
    for (const group of document.querySelectorAll<HTMLElement>('[data-stagger]')) {
      const items = Array.from(group.children);
      if (!items.length) continue;
      gsap.from(items, {
        y: 30,
        scale: 0.965,
        opacity: 0,
        duration: 0.66,
        stagger: 0.085,
        ease: 'power3.out',
        clearProps: 'transform,opacity',
        scrollTrigger: { trigger: group, start: 'top 89%', once: true },
      });
    }
    for (const el of document.querySelectorAll<HTMLElement>('[data-count]')) {
      const final = el.textContent!;
      const value = { n: 0 };
      gsap.to(value, {
        n: Number(el.dataset.count),
        ...odometer,
        scrollTrigger: { trigger: el, once: true },
        onUpdate: () => {
          el.textContent = Math.round(value.n).toLocaleString('en-US');
        },
        onComplete: () => {
          el.textContent = final;
        },
      });
      gsap.context()?.add(() => () => {
        el.textContent = final;
      });
    }
  });
  media.add('(min-width:960px) and (pointer:fine) and (prefers-reduced-motion:no-preference)', () => {
    const cleanups: Array<() => void> = [];
    for (const el of document.querySelectorAll<HTMLElement>('[data-parallax]')) {
      const depth = Number(el.dataset.parallax || 18);
      const tween = gsap.fromTo(
        el,
        { y: depth },
        {
          y: -depth,
          ease: 'none',
          scrollTrigger: {
            trigger: el,
            start: 'top bottom',
            end: 'bottom top',
            scrub: 0.9,
          },
        },
      );
      cleanups.push(() => {
        tween.scrollTrigger?.kill();
        tween.kill();
        gsap.set(el, { clearProps: 'transform' });
      });
    }
    for (const card of document.querySelectorAll<HTMLElement>('[data-spotlight]')) {
      const onMove = (e: PointerEvent) => {
        const rect = card.getBoundingClientRect();
        card.style.setProperty('--mx', ((e.clientX - rect.left) / rect.width) * 100 + '%');
        card.style.setProperty('--my', ((e.clientY - rect.top) / rect.height) * 100 + '%');
        card.dataset.spotActive = '1';
      };
      const onLeave = () => {
        delete card.dataset.spotActive;
      };
      card.addEventListener('pointermove', onMove, { passive: true });
      card.addEventListener('pointerleave', onLeave, { passive: true });
      cleanups.push(() => {
        card.removeEventListener('pointermove', onMove);
        card.removeEventListener('pointerleave', onLeave);
        delete card.dataset.spotActive;
      });
    }
    const lenis = new Lenis({
      lerp: 0.088,
      wheelMultiplier: 0.95,
      smoothWheel: true,
      anchors: { offset: -86 },
      allowNestedScroll: true,
    });
    const frame = (seconds: number) => lenis.raf(seconds * 1000);
    lenis.on('scroll', ScrollTrigger.update);
    gsap.ticker.add(frame);
    return () => {
      cleanups.forEach((fn) => fn());
      gsap.ticker.remove(frame);
      lenis.destroy();
    };
  });
}
