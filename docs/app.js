const REPO = "AnbumathiVendan/WhiteDictate";
const LATEST_API = `https://api.github.com/repos/${REPO}/releases/latest`;
const RELEASES_URL = `https://github.com/${REPO}/releases/latest`;

function parseSemver(tag) {
  return String(tag || "")
    .replace(/^v/i, "")
    .split(".")
    .map((n) => parseInt(n, 10) || 0);
}

function isNewerVersion(candidateTag, currentTag) {
  if (!currentTag) return true;
  const a = parseSemver(candidateTag);
  const b = parseSemver(currentTag);
  const len = Math.max(a.length, b.length);
  for (let i = 0; i < len; i++) {
    const av = a[i] || 0;
    const bv = b[i] || 0;
    if (av !== bv) return av > bv;
  }
  return false;
}

function applyReleaseData(data) {
  const versionPill = document.getElementById("version-pill");
  const dmgBtn = document.getElementById("download-dmg-btn");
  const dmgLabel = document.getElementById("download-dmg-label");
  const zipBtn = document.getElementById("download-zip-btn");
  const zipLabel = document.getElementById("download-zip-label");
  const releaseTitle = document.getElementById("release-title");
  const releaseNotes = document.getElementById("release-notes");
  const releaseLink = document.getElementById("release-page-link");

  const tag = data.tag_name || "latest";
  versionPill.textContent = `Latest ${tag} • Apple Silicon macOS`;
  releaseTitle.textContent = data.name || `WhiteDictate ${tag}`;
  releaseLink.href = data.html_url || RELEASES_URL;

  if (data.dmg_url) {
    dmgBtn.href = data.dmg_url;
    const mb = Math.round((data.dmg_size || 0) / (1024 * 1024));
    dmgLabel.textContent = mb > 0 ? `Download ${tag} (.dmg • ${mb} MB)` : `Download ${tag} (.dmg)`;
  } else if (data.zip_url) {
    dmgBtn.href = data.zip_url;
    dmgLabel.textContent = `Download ${tag} (.zip)`;
  } else {
    dmgBtn.href = data.html_url || RELEASES_URL;
  }

  if (data.zip_url) {
    zipBtn.href = data.zip_url;
    zipLabel.textContent = "Download .zip Archive";
  }

  const body = (data.body || "").trim();
  releaseNotes.textContent = body || "Automated macOS Apple Silicon release built via GitHub Actions.";
}

async function hydrateLatestRelease() {
  let currentTag = "";

  // 1. Load self-hosted docs/latest.json first (never rate-limited by GitHub API)
  try {
    const localRes = await fetch(`./latest.json?t=${Date.now()}`, { cache: "no-store" });
    if (localRes.ok) {
      const localData = await localRes.json();
      if (localData && localData.tag_name) {
        currentTag = localData.tag_name;
        applyReleaseData(localData);
      }
    }
  } catch {
    // Keep static HTML defaults if local latest.json is unavailable
  }

  // 2. Optionally check GitHub API for release notes or a newer tag
  try {
    const res = await fetch(LATEST_API, {
      cache: "no-store",
      headers: { Accept: "application/vnd.github+json" },
    });
    if (!res.ok) return;

    const rel = await res.json();
    const tag = rel.tag_name || "";
    const assets = Array.isArray(rel.assets) ? rel.assets : [];

    const dmgAsset =
      assets.find((a) => a.name && a.name.toLowerCase().endsWith(".dmg") && /\d+\.\d+/.test(a.name)) ||
      assets.find((a) => a.name && a.name.toLowerCase().endsWith(".dmg"));
    const zipAsset =
      assets.find((a) => a.name && a.name.toLowerCase().endsWith(".zip") && /\d+\.\d+/.test(a.name)) ||
      assets.find((a) => a.name && a.name.toLowerCase().endsWith(".zip"));

    if (!currentTag || tag === currentTag || isNewerVersion(tag, currentTag)) {
      applyReleaseData({
        tag_name: tag || currentTag,
        name: rel.name,
        html_url: rel.html_url,
        dmg_url: dmgAsset?.browser_download_url,
        dmg_size: dmgAsset?.size,
        zip_url: zipAsset?.browser_download_url,
        zip_size: zipAsset?.size,
        body: rel.body,
      });
    }
  } catch {
    // Rate-limited or offline: keep docs/latest.json values intact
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
