export function Wordmark() {
  return <a className="wordmark" href="/" aria-label="SwipeTennis home">
    <svg viewBox="0 0 32 32" aria-hidden="true">
      <circle cx="16" cy="16" r="16" />
      <path d="M1 10.2A16 16 0 0 1 21.8 31M10.2 1A16 16 0 0 0 31 21.8"
        fill="none" strokeWidth="1.9" />
    </svg>
    swipe<span>tennis</span><b>.</b>
  </a>;
}

export type Listings = { ios: string | null; android: string | null };

export function StoreLinks({ ios, android }: Listings) {
  const pending = !ios && !android ? "SwipeTennis is coming soon." :
    !ios ? "Coming soon to the App Store." : !android ? "Coming soon to Google Play." : null;
  return <div className="availability">
    <div className="stores">
      <a href={ios ?? "https://apps.apple.com/us/iphone/search?term=SwipeTennis"}>
        <svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
          <path d="M17.05 12.55c-.02-2.76 2.25-4.1 2.35-4.17a5.07 5.07 0 0 0-4-2.17c-1.68-.17-3.31 1.01-4.16 1.01-.88 0-2.2-.99-3.63-.96a5.38 5.38 0 0 0-4.54 2.77c-1.97 3.39-.5 8.38 1.38 11.12.94 1.34 2.03 2.83 3.45 2.78 1.39-.05 1.91-.89 3.6-.89 1.66 0 2.15.89 3.61.86 1.5-.03 2.44-1.34 3.35-2.7a11.1 11.1 0 0 0 1.54-3.13c-.04-.02-2.92-1.12-2.95-4.52ZM14.49 4.39A4.92 4.92 0 0 0 15.63.85a5.01 5.01 0 0 0-3.27 1.68 4.7 4.7 0 0 0-1.17 3.41 4.17 4.17 0 0 0 3.3-1.55Z" />
        </svg>
        <span>{ios ? "Download on the" : "Search the"}<strong>App Store</strong></span>
      </a>
      <a href={android ?? "https://play.google.com/store/search?q=SwipeTennis&c=apps"}>
        <svg viewBox="0 0 24 26" aria-hidden="true">
          <path fill="#4285f4" d="M1 1.5Q.4 2 .4 3v20q0 1 .6 1.5L13 13Z"/>
          <path fill="#34a853" d="M1 1.5Q2 .5 3.4 1.3L17 9l-4 4Z"/>
          <path fill="#ea4335" d="M1 24.5q1 1 2.4.2L17 17l-4-4Z"/>
          <path fill="#fbbc04" d="M13 13l4-4 5.2 3q1.4 1 0 2L17 17Z"/>
        </svg>
        <span>{android ? "Get it on" : "Search"}<strong>Google Play</strong></span>
      </a>
    </div>
    {pending && <p>{pending} Searches may show other games.</p>}
  </div>;
}
