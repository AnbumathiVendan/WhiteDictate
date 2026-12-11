const REPO = "AnbumathiVendan/WhiteDictate";
const LATEST_API = `https://api.github.com/repos/${REPO}/releases/latest`;
const RELEASES_URL = `https://github.com/${REPO}/releases`;
const FALLBACK_VERSION = "1.1.0";
const FALLBACK_TAG = `v${FALLBACK_VERSION}`;
const FALLBACK_DMG_URL = `https://github.com/${REPO}/releases/download/${FALLBACK_TAG}/WhiteDictate-${FALLBACK_VERSION}-macOS-arm64.dmg`;
const FALLBACK_ZIP_URL = `https://github.com/${REPO}/releases/download/${FALLBACK_TAG}/WhiteDictate-${FALLBACK_VERSION}-macOS-arm64.zip`;

async function hydrateLatestRelease() {
  const versionPill = document.getElementById("version-pill");
  const dmgBtn = document.getElementById("download-dmg-btn");
  const dmgLabel = document.getElementById("download-dmg-label");
  const zipBtn = document.getElementById("download-zip-btn");
  const zipLabel = document.getElementById("download-zip-label");
  const releaseTitle = document.getElementById("release-title");
  const releaseNotes = document.getElementById("release-notes");
  const releaseLink = document.getElementById("release-page-link");

  try {
    const res = await fetch(LATEST_API, {
      cache: "no-store",
      headers: { Accept: "application/vnd.github+json" },
    });
    if (!res.ok) {
      throw new Error(`HTTP ${res.status}`);
    }
    const rel = await res.json();
    const tag = rel.tag_name || "v1.0.0";
    const assets = Array.isArray(rel.assets) ? rel.assets : [];

    const dmgAsset = assets.find((a) => a.name && a.name.toLowerCase().endsWith(".dmg"));
    const zipAsset = assets.find((a) => a.name && a.name.toLowerCase().endsWith(".zip"));

    versionPill.textContent = `Latest ${tag} • Apple Silicon macOS`;
    releaseTitle.textContent = rel.name || `WhiteDictate ${tag}`;
    releaseLink.href = rel.html_url || RELEASES_URL;

    if (dmgAsset) {
      dmgBtn.href = dmgAsset.browser_download_url;
      const mb = Math.round((dmgAsset.size || 0) / (1024 * 1024));
      dmgLabel.textContent = mb > 0 ? `Download ${tag} (.dmg • ${mb} MB)` : `Download ${tag} (.dmg)`;
    } else if (zipAsset) {
      dmgBtn.href = zipAsset.browser_download_url;
      dmgLabel.textContent = `Download ${tag} (.zip)`;
    } else {
      dmgBtn.href = rel.html_url || RELEASES_URL;
    }

    if (zipAsset) {
      zipBtn.href = zipAsset.browser_download_url;
      zipLabel.textContent = "Download .zip Archive";
    }

    const body = (rel.body || "").trim();
    releaseNotes.textContent = body || "Automated macOS Apple Silicon release built via GitHub Actions.";
  } catch {
    versionPill.textContent = `Latest ${FALLBACK_TAG} • Apple Silicon macOS`;
    dmgBtn.href = FALLBACK_DMG_URL;
    dmgLabel.textContent = `Download ${FALLBACK_TAG} (.dmg)`;
    zipBtn.href = FALLBACK_ZIP_URL;
    zipLabel.textContent = `Download ${FALLBACK_TAG} (.zip)`;
    releaseTitle.textContent = `WhiteDictate ${FALLBACK_TAG}`;
    releaseNotes.textContent =
      "Download the latest macOS Apple Silicon build above, or view all releases on GitHub.";
  }
}

document.getElementById("copy-xattr-btn")?.addEventListener("click", async () => {
  const cmd = document.getElementById("xattr-cmd")?.textContent || "";
  const btn = document.getElementById("copy-xattr-btn");
  try {
    await navigator.clipboard.writeText(cmd);
    if (btn) {
      btn.textContent = "Copied!";
      setTimeout(() => {
        btn.textContent = "Copy";
      }, 1800);
    }
  } catch {
    // Clipboard unavailable
  }
});

hydrateLatestRelease();
