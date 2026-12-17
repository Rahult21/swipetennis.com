import { useState } from "react";
import "./cup.css";

export default function ClubInvite() {
  const [copied,setCopied] = useState("");
  const token = window.location.pathname.match(/^\/club\/invite\/([a-f0-9]{64})$/)?.[1];
  const download = token ? `/club/download/${token}` : undefined;
  const query = new URLSearchParams(window.location.search);
  const unavailable = query.get("store") === "unavailable";

  return <div className="cup-page">
    <header className="cup-header">
      <a className="wordmark" href="/" aria-label="SwipeTennis home">
        <span className="brand-ball" aria-hidden="true"/>swipe<span>tennis</span><span className="brand-period">.</span>
      </a>
      <span>CLUBS</span>
    </header>
    <main className="cup-invite">
      <div className="court-art" aria-hidden="true">
        <div className="art-court"><i className="art-singles"/><i className="art-service"/><i className="art-net"/><i className="art-ball"/></div>
      </div>
      <section className="cup-copy" aria-labelledby="club-heading">
        <h1 id="club-heading">{token ? <>You’re invited<br/>to join a <em>club.</em></> : "Check your invitation."}</h1>
        {token ? <>
          <p>Individual links admit one player. Group links require club approval. Links expire in seven days. Already have SwipeTennis? Open the app on your iPhone or iPad to join the club.</p>
          <a className="cup-open" href={`swipetennis://club/invite/${token}`}>Open SwipeTennis</a>
          {unavailable ? <p role="status">An install link is currently unavailable. Ask your club admin for access to SwipeTennis, then reopen this invitation.</p> :
            <p><a className="cup-home" href={download}>Install SwipeTennis</a></p>}
          <p className="cup-requirement">New player? Install SwipeTennis first, then reopen the link or paste it in My Clubs.</p>
          <button type="button" className="cup-home" onClick={async () => {
            try { await navigator.clipboard.writeText(location.origin+location.pathname); setCopied("Link copied"); }
            catch { setCopied("Copy this page’s address from your browser"); }
          }}>Copy invitation</button>
          <p role="status">{copied}</p>
        </> : <p>Ask the club admin for a new link.</p>}
      </section>
    </main>
  </div>;
}
