# Jesser Lab website

Source for the Jesser Lab website, built with [Quarto](https://quarto.org) and published with GitHub Pages.

## One-time setup

### 1. Install the tools

- Install [Quarto](https://quarto.org/docs/get-started/). RStudio already bundles a version, but installing the latest is better.
- Open this folder in RStudio (File > New Project > Existing Directory).
- In the RStudio Terminal, run `quarto preview` to open the site in your browser. It reloads every time you save a file.

### 2. Put it on GitHub

1. Create a new **public** repository on GitHub (for example `jesser-lab-website`). Don't add a README.
2. In the RStudio Terminal, from this folder:
   ```bash
   git init
   git add .
   git commit -m "First version of lab website"
   git branch -M main
   git remote add origin https://github.com/kjojess/jesser-lab-website.git
   git push -u origin main
   ```
3. On GitHub, go to **Settings > Pages**, and under *Build and deployment* set **Source** to **GitHub Actions**.
4. Go to the **Actions** tab. The "Update and publish site" workflow runs on every push. When it turns green, the site is live at `https://kjojess.github.io/jesser-lab-website/` until the custom domain is set up.

### 3. Connect your custom domain

The site is set up for `jesserlab.org`. If you choose a different domain, change it in two places: the `CNAME` file and `site-url` in `_quarto.yml`.

1. Buy the domain from any registrar (Cloudflare, Namecheap, Porkbun, Squarespace Domains, etc.). It usually costs about $10–15 a year. Turn on auto-renew so the domain can't lapse.
2. On GitHub, verify the domain first. This protects it from takeover. Go to your **profile** Settings > Pages > *Add a domain*, and add the TXT record it shows you at your registrar.
3. At your registrar's DNS settings, add:
   - Four **A** records for `@` (the bare domain) pointing to `185.199.108.153`, `185.199.109.153`, `185.199.110.153`, and `185.199.111.153`
   - One **CNAME** record for `www` pointing to `kjojess.github.io`
4. In the repository's **Settings > Pages**, enter `jesserlab.org` under *Custom domain* and save. When the DNS check passes (minutes to a day), tick **Enforce HTTPS**.

### 4. Automatic publication updates (PubMed)

The publication list lives in `data/publications.yml`. Every Monday a GitHub Action searches PubMed and adds any new papers. It never changes entries you have edited by hand. It only fills in missing DOIs and PubMed IDs. This works as soon as the site is on GitHub, with no account or key needed.

- **The search** is `pubmed_query` in `data/sources.yml`:
  `(Jesser KJ[au] OR Jesser K[au]) AND 2010:3000[dp] NOT preprint[pt]`.
  Paste it into pubmed.gov to see exactly what it finds. The date limit drops two older clinical papers by a different "Jesser K", and preprints are skipped.
- **If a wrong paper slips in**, add its PubMed ID to `exclude_pmids` in the same file. Deleting it from `publications.yml` alone isn't enough, because it would come back the next week.
- **Papers PubMed doesn't index** (for example *Journal of Water and Health*) stay on the site as long as they are in `publications.yml`. Add new ones by hand.
- **Mentee (⁺) and co-first (\*) markers** can't come from PubMed. Add them to new entries by hand. If a paper was listed in `manuscripts.yml`, its marked-up author list carries over automatically when it is published.
- **Optional:** an NCBI API key raises the request limit. The weekly run doesn't need one, but you can add it as a repository secret named `NCBI_API_KEY`.

To run the update yourself, click **Actions > Update and publish site > Run workflow** on GitHub, or run `Rscript scripts/update_publications.R` locally (it needs the `httr2` and `yaml` packages).

ORCID is still available as an alternative: set `source: orcid` and add your iD in `data/sources.yml`.

## Everyday editing

| To... | Edit |
|---|---|
| Change page text | `index.qmd`, `research.qmd`, `bio.qmd`, `teaching.qmd`, `join.qmd` |
| Add a news item | Copy a folder in `news/posts/`, rename it (e.g. `2027-02-new-grant`), and edit its `index.qmd`. It appears on the News page and home page automatically. |
| Add or fix a paper | `data/publications.yml`. Higher `rank` = listed first. Use `*` for co-first authors and `⁺` for mentees. Add `hide: true` to leave a paper off. |
| List a manuscript under review | `data/manuscripts.yml`. When it is published, the updater moves it over if the title matches. |
| Add your photo | Save it as `images/headshot.jpg` and change `image:` at the top of `bio.qmd` |
| Change colors or fonts | `styles.scss` |
| Change the menu | `navbar` in `_quarto.yml` |

Then commit and push. The site rebuilds in about two minutes.

## Before you announce the site

- [ ] Check the dates on the three starter news posts (`news/posts/`). The K01 and paper dates are estimates.
- [ ] Read the Research and Bio pages for accuracy and voice.
- [ ] Add your headshot.
- [ ] Add Google Scholar and ORCID links in `publications.qmd` if you want them (they are commented out).
- [ ] Spot-check volume and page details in `data/publications.yml`, and add DOIs if you want links before the first ORCID update runs.

## Files

```
_quarto.yml            site settings, menu, footer
styles.scss            colors, fonts, layout
index.qmd              home page
_plate.md              hero illustration (generated SVG)
research.qmd           research areas + current projects
publications.qmd       publications page (built from data/)
news.qmd, news/posts/  news listing and posts
teaching.qmd, bio.qmd, join.qmd
data/publications.yml  published papers (auto-updated)
data/manuscripts.yml   submitted / in review (edit by hand)
data/sources.yml       PubMed search and update settings
scripts/update_publications.R
_templates/            how publication and news lists are drawn
.github/workflows/publish.yml   build, update, and deploy
CNAME                  your custom domain
```
