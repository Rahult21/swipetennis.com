/// <reference types="vite/client" />
import { useEffect, useRef, useState } from "react";
import { type Listings, StoreLinks, Wordmark } from "./Brand";
import landscape from "../apple/SwipeTennis/Launch/CourtLaunchLandscape@3x.jpg";
import portrait from "../apple/SwipeTennis/Launch/CourtLaunchPortrait@3x.jpg";
import melbourne from "../apple/SwipeTennis/Assets.xcassets/SlamMelbourne.imageset/stadium.jpg";
import paris from "../apple/SwipeTennis/Assets.xcassets/SlamParis.imageset/stadium.jpg";
import london from "../apple/SwipeTennis/Assets.xcassets/SlamLondon.imageset/stadium.jpg";
import newYork from "../apple/SwipeTennis/Assets.xcassets/SlamNewYork.imageset/stadium.jpg";
import quickStart from "../apple/SwipeTennis/Media/QuickStart.mp4";

const majors = [
  { city: "Melbourne", surface: "Hard court", image: melbourne },
  { city: "Paris", surface: "Clay", image: paris },
  { city: "London", surface: "Grass", image: london },
  { city: "New York", surface: "Hard court", image: newYork },
];

function Preview() {
  const dialog = useRef<HTMLDialogElement>(null);
  const film = useRef<HTMLVideoElement>(null);

  function watch() {
    dialog.current?.showModal();
    // Native controls remain available when the browser blocks playback.
    if (film.current) {
      if (!film.current.hasAttribute("src")) film.current.src = quickStart;
      film.current.play().catch(() => {});
    }
  }

  return <>
    <button className="watch" type="button" onClick={watch} aria-haspopup="dialog">
      <span className="play"><svg width="18" height="18" viewBox="0 0 18 18" aria-hidden="true">
        <path d="M4 2v14l12-7Z" fill="currentColor"/>
      </svg></span>
      Watch gameplay
    </button>
    <dialog ref={dialog} aria-label="SwipeTennis gameplay preview"
      onClick={event => { if (event.target === dialog.current) dialog.current.close(); }}
      onClose={() => film.current?.pause()}>
      <div className="film">
        <div>SwipeTennis gameplay
          <button type="button" aria-label="Close video" onClick={() => dialog.current?.close()}>×</button>
        </div>
        <video ref={film} controls playsInline preload="none"
          aria-label="A serve, return, deep forehand and short backhand in SwipeTennis" />
      </div>
    </dialog>
  </>;
}

export default function App() {
  const [listings, setListings] = useState<Listings>({ ios: null, android: null });

  useEffect(() => {
    const controller = new AbortController();
    fetch("/download/links", { signal: controller.signal })
      .then(response => response.ok ? response.json() : null)
      .then(data => { if (data) setListings(data); })
      .catch(() => { /* Keep the store searches available offline or in local previews. */ });
    return () => controller.abort();
  }, []);

  return <>
    <main>
      <section className="hero" id="top" aria-labelledby="headline">
        <picture>
          <source media="(max-width: 700px)" srcSet={portrait} />
          <img src={landscape} alt="" fetchPriority="high" />
        </picture>
        <header className="wrap masthead">
          <Wordmark />
          <nav aria-label="Main">
            <a href="#tour">The tour</a>
            <a href="#modes">Game modes</a>
          </nav>
          <a className="get-app" href="#download">
            Get the app
            <svg width="18" height="18" viewBox="0 0 24 24" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" fill="none" aria-hidden="true">
              <path d="M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4"/>
            </svg>
          </a>
        </header>
        <div className="wrap hero-body">
          <div>
            <p className="eyebrow">3D mobile tennis</p>
            <h1 id="headline">One swipe.<br/><em>Four majors.</em></h1>
            <p className="intro">Aim down the line or cut a sharp angle. Chase all four titles or challenge your friends to a Quick Cup.</p>
            <StoreLinks {...listings} />
          </div>
          <Preview />
        </div>
      </section>
      <section className="wrap tour" id="tour" aria-labelledby="tour-title">
        <p className="eyebrow">The world tour</p>
        <h2 id="tour-title">Four cities. <em>Three surfaces.</em></h2>
        <div className="venues">
          {majors.map(({ city, surface, image }) =>
            <figure key={city}>
              <img src={image} alt="" loading="lazy" />
              <figcaption>{city}<span>{surface}</span></figcaption>
            </figure>
          )}
        </div>
      </section>
      <section className="wrap modes" id="modes" aria-labelledby="modes-title">
        <div>
          <p className="eyebrow">Game modes</p>
          <h2 id="modes-title">Who’s on the <br/><em>other side?</em></h2>
        </div>
        <dl>
          <dt>Practice</dt>
          <dd>Work on passing shots against a serve-and-volley player, or outlast a baseliner in a long rally.</dd>
          <dt>Quick Cup</dt>
          <dd>Send friends a code for a four- or eight-player draw. AI opponents can fill the open spots.</dd>
          <dt>Clubs</dt>
          <dd>Bring your regular group together for club tournaments and see who takes home the title.</dd>
        </dl>
      </section>
      <section className="download" id="download" aria-labelledby="download-title">
        <div className="wrap">
          <h2 id="download-title">Take the court <em>with you.</em></h2>
          <StoreLinks {...listings} />
        </div>
      </section>
    </main>
    <footer><div className="wrap"><Wordmark /><a href="#top">Back to top ↑</a></div></footer>
  </>;
}
