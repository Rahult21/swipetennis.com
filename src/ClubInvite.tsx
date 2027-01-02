import { useEffect, useState } from "react";
import { Wordmark } from "./Brand";
import "./cup.css";

type Preview = { publicLink?: boolean; group?: boolean; expiresAt: number };

export default function ClubInvite() {
  const [copied,setCopied] = useState("");
  const token = window.location.pathname.match(/^\/club\/invite\/([a-f0-9]{64})$/)?.[1];
  const download = token ? `/club/download/${token}` : undefined;
  const query = new URLSearchParams(window.location.search);
  const unavailable = query.get("store") === "unavailable";

  const [preview,setPreview] = useState<Preview | null>(null);
  const [expired,setExpired] = useState(false);
  useEffect(() => {
    if (!token) return;
    const controller = new AbortController();
    let timer: number | undefined;
    fetch(`/api/club-invites/${token}`, { signal: controller.signal, cache: "no-store", credentials: "omit" })
      .then(async response => {
        if (response.status === 404 || response.status === 410) { setExpired(true); return; }
        if (!response.ok) return;
        const info: Preview = await response.json();
        if (controller.signal.aborted || !Number.isFinite(info.expiresAt)) return;
        setPreview(info);
        timer = window.setTimeout(() => setExpired(true), Math.max(0,info.expiresAt-Date.now()));
      })
      .catch(() => { /* Keep the app link usable when the preview is offline. */ });
    return () => { controller.abort(); window.clearTimeout(timer); };
  }, [token]);

  return <div className="cup-page">
    <header className="cup-header">
      <Wordmark />
      <span>CLUBS</span>
    </header>
    <main className="cup-invite">
      <div className="court-art" aria-hidden="true">
        <div className="art-court"><i className="art-singles"/><i className="art-service"/><i className="art-net"/><i className="art-ball"/></div>
      </div>
      <section className="cup-copy" aria-labelledby="club-heading">
        <h1 id="club-heading">{token && !expired ? <>You’re invited<br/>to join a <em>club.</em></> : "Check your invitation."}</h1>
        {token && !expired ? <>
          <p>{!preview ? "Open this invitation in SwipeTennis on your iPhone or iPad."
            : preview.publicLink ? "Anyone with this link can sign in to SwipeTennis and join immediately."
            : preview.group ? "Request to join in SwipeTennis. The club admin will review your request."
            : "This invitation admits one player. Sign in to SwipeTennis to accept it."}</p>
          {preview && <p>Expires {new Date(preview.expiresAt).toLocaleString(undefined, {dateStyle:"medium", timeStyle:"short"})}.</p>}
          <a className="cup-open" href={`swipetennis://club/invite/${token}`}>Open SwipeTennis</a>
          {unavailable ? <p role="status">An install link is currently unavailable. Ask your club admin for access to SwipeTennis, then reopen this invitation.</p> :
            <p><a className="cup-home" href={download}>Install SwipeTennis</a></p>}
          <p className="cup-requirement">New player? Install SwipeTennis first, then reopen the link or paste it in My Clubs.</p>
          <button type="button" className="cup-home" onClick={async () => {
            try { await navigator.clipboard.writeText(location.origin+location.pathname); setCopied("Link copied"); }
            catch { setCopied("Copy this page’s address from your browser"); }
          }}>Copy invitation</button>
          <p role="status">{copied}</p>
        </> : <p>This link has expired or is unavailable. Ask the club admin for a new link.</p>}
      </section>
    </main>
  </div>;
}
