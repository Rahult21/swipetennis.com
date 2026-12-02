import { createRoot } from "react-dom/client";
import App from "./App";
import ClubInvite from "./ClubInvite";
import CupInvite from "./CupInvite";
import "./scorer.css";
import "./style.css";
const path = window.location.pathname;
createRoot(document.getElementById("root")!).render(
  path.startsWith("/club/invite/") ? <ClubInvite /> : path.startsWith("/cup/") ? <CupInvite /> : <App />
);
