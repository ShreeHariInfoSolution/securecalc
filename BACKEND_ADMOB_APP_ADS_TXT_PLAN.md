# Backend / Server Plan: AdMob `app-ads.txt` Hosting & App Verification

**Project:** Calnox / SecureCalc (`com.shis.securecalc`)  
**Domain:** `https://synqerp.com` *(Root domain — NOT `/calculatorchat`)*  
**Purpose:** Allow Google AdMob to verify app ownership for the new AdMob Publisher account (`pub-8370441946348769`) and lift **"Limited ad serving / Requires review"** on Android and iOS.

---

## 1. What Backend / DevOps Needs to Deploy

Host a publicly accessible plain-text file at the **exact root URL**:

- **URL:** `https://synqerp.com/app-ads.txt`
- **Exact File Content (single line, UTF-8 without BOM):**

```text
google.com, pub-8370441946348769, DIRECT, f08c47fec0942fa0
```

> [!IMPORTANT]
> **Must be at the root domain (`/app-ads.txt`)** — **NOT** `/calculatorchat/app-ads.txt` and **NOT** `/calculatorchat/api/app-ads.txt`. Google's AdMob crawler only fetches `/app-ads.txt` from the root of the developer website listed on Google Play / App Store.

---

## 2. Mandatory HTTP & Crawler Requirements

To ensure AdMob's crawler (`Google-adstxt`) passes verification on the first try:

1. **HTTP Status:** Must return **`200 OK`** directly (or at most one clean `301`/`302` redirect from `http://` or `www.synqerp.com` to `https://synqerp.com/app-ads.txt`). Do **not** redirect to a login page, homepage, or a different domain.
2. **Content-Type Header:** Must be **`text/plain`** or **`text/plain; charset=utf-8`** (never `text/html` or `application/json`, and must **not** hit an SPA fallback `index.html`).
3. **Authentication:** Completely **public** — no `Authorization` header, cookie, or session check.
4. **WAF / Cloudflare / Rate-Limiter:** Do **not** challenge or block `User-Agent: Google-adstxt` (HTTP `403`, `429`, `503`, or JS/CAPTCHA challenges will fail AdMob verification).
5. **`robots.txt` Check:** If `https://synqerp.com/robots.txt` exists, ensure it does **not** disallow `/` or `/app-ads.txt` for `Google-adstxt` or `*`.

---

## 3. Server Implementation Options (Pick the Stack Running on `synqerp.com`)

### Option A: Nginx (Recommended)
Place `app-ads.txt` at `/var/www/synqerp/app-ads.txt` (or serve directly in the `synqerp.com` `server {}` block):

```nginx
location = /app-ads.txt {
    default_type text/plain;
    charset utf-8;
    add_header Cache-Control "public, max-age=3600";
    # Either serve from disk:
    alias /var/www/synqerp/app-ads.txt;
    # Or return inline directly without needing a file on disk:
    # return 200 "google.com, pub-8370441946348769, DIRECT, f08c47fec0942fa0\n";
}
```
Reload Nginx after editing:
```bash
sudo nginx -t && sudo systemctl reload nginx
```

### Option B: Node.js / Express (Root App on `synqerp.com`)
If the root domain `synqerp.com` is routed through Express (not only `/calculatorchat`):

```js
app.get('/app-ads.txt', (req, res) => {
  res.set('Content-Type', 'text/plain; charset=utf-8');
  res.set('Cache-Control', 'public, max-age=3600');
  res.status(200).send('google.com, pub-8370441946348769, DIRECT, f08c47fec0942fa0\n');
});
```

### Option C: Apache
Put `app-ads.txt` in the root `DocumentRoot` of `synqerp.com` and ensure `.htaccess` / `RewriteRule` does not rewrite `/app-ads.txt` to `index.php` or `index.html`:

```apache
RewriteCond %{REQUEST_URI} ^/app-ads\.txt$ [NC]
RewriteRule ^ - [L]
```

---

## 4. Verification Checklist (Run Before Confirming Done)

Run these two `curl` checks from any machine:

```bash
# 1. Standard fetch (must show HTTP 200, text/plain, and exact body)
curl -iL https://synqerp.com/app-ads.txt

# 2. Simulate Google's app-ads.txt crawler (must NOT return 403/503/HTML)
curl -iL -A "Google-adstxt" https://synqerp.com/app-ads.txt
```

**Expected output:**
```http
HTTP/2 200
content-type: text/plain; charset=utf-8

google.com, pub-8370441946348769, DIRECT, f08c47fec0942fa0
```

Also verify `www` (if DNS has `www.synqerp.com`):
```bash
curl -iL https://www.synqerp.com/app-ads.txt
```

---

## 5. Next Steps After Backend Confirms Live

1. **Google Play Console:** Ensure **Calnox -> Store settings -> Website** is set to `https://synqerp.com` (matching the domain hosting `/app-ads.txt`).
2. **App Store Connect (when iOS goes live):** Set the **Marketing URL** to `https://synqerp.com`.
3. **AdMob Console:** Open **Apps -> app-ads.txt -> Check for updates** to trigger re-crawl and verify `Calnox (Android)`.
4. **Update Flutter App IDs:** Once verified, create/copy the new `pub-8370441946348769` **App IDs** (Android & iOS) and **Banner + Interstitial Ad Unit IDs** so the frontend can replace the old `1329122592803385` IDs.
