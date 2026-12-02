import "./cup.css";

export default function ClubInvite() {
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
          <p>Open SwipeTennis on your iPhone or iPad to see the club and respond to the invitation.</p>
          <a className="cup-open" href={`swipetennis://club/invite/${token}`}>Open SwipeTennis</a>
          {unavailable ? <p role="status">SwipeTennis is currently unavailable in your App Store.</p> :
            <p><a className="cup-home" href={download}>Get SwipeTennis from the App Store</a></p>}
          <p className="cup-requirement">After downloading, open the original invitation link again to join the club.</p>
        </> : <p>Ask the club admin for a new link.</p>}
      </section>
    </main>
  </div>;
}
