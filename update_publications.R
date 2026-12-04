#!/usr/bin/env Rscript
# ---------------------------------------------------------------------------
# Update data/publications.yml automatically.
#
# Source is set in data/sources.yml:
#   source: pubmed  -> searches PubMed with your query (default; no account needed)
#   source: orcid   -> reads your ORCID record, with author lists from Crossref
#
# What it does:
#   - adds new papers it finds (newest get the highest rank)
#   - fills in missing DOIs / PMIDs on papers already listed
#   - moves a manuscript out of data/manuscripts.yml once it is published
#   - skips preprints and anything listed under exclude_pmids / exclude_dois
#
# Hand edits are never overwritten: existing entries only get empty fields
# filled in. Run locally with:  Rscript scripts/update_publications.R
# GitHub Actions also runs it every week (see .github/workflows/publish.yml).
# ---------------------------------------------------------------------------

suppressPackageStartupMessages({
  library(httr2)
  library(yaml)
})

pubs_path <- "data/publications.yml"
mss_path  <- "data/manuscripts.yml"
cfg_path  <- "data/sources.yml"

# ---- helpers ---------------------------------------------------------------

`%||%` <- function(a, b) if (is.null(a) || length(a) == 0 || identical(a, "") || all(is.na(a))) b else a

# Always read files as UTF-8 (author names have accents, ⁺ markers, etc.)
read_yml <- function(path) {
  txt <- readLines(path, warn = FALSE, encoding = "UTF-8")
  yaml.load(paste(txt, collapse = "\n"))
}

norm_title <- function(x) {
  x <- tolower(x %||% "")
  x <- gsub("<[^>]+>", "", x)
  x <- iconv(x, "UTF-8", "ASCII//TRANSLIT", sub = "")
  x <- gsub("[^a-z0-9]+", " ", x)
  trimws(x)
}

norm_doi <- function(x) {
  x <- tolower(trimws(x %||% ""))
  sub("^https?://(dx\\.)?doi\\.org/", "", x)
}

# Share of words two titles have in common (0-1). Catches small wording
# differences between your CV and the published title.
title_similarity <- function(a, b) {
  wa <- unique(strsplit(norm_title(a), " ")[[1]]); wa <- wa[nchar(wa) > 2]
  wb <- unique(strsplit(norm_title(b), " ")[[1]]); wb <- wb[nchar(wb) > 2]
  if (length(wa) == 0 || length(wb) == 0) return(0)
  length(intersect(wa, wb)) / length(union(wa, wb))
}

# Surname of the first author, without * or ⁺ markers: "F. Lamar⁺, ..." -> "lamar"
first_author <- function(authors) {
  a <- trimws(strsplit(authors %||% "", ",")[[1]][1] %||% "")
  a <- gsub("[*⁺]", "", a)
  tolower(tail(strsplit(a, " ")[[1]], 1) %||% "")
}

# "Kelsey J." -> "K.J."
initials <- function(given) {
  if (is.null(given) || given == "") return("")
  parts <- unlist(strsplit(gsub("\\.", " ", given), "[ ]+"))
  parts <- parts[parts != ""]
  out <- vapply(parts, function(p) paste0(substr(strsplit(p, "-")[[1]], 1, 1), ".", collapse = "-"), character(1))
  paste0(out, collapse = "")
}

# PubMed style "Jesser KJ" -> "K.J. Jesser"; group names pass through
pubmed_name <- function(n) {
  m <- regmatches(n, regexec("^(.*) ([A-Z]{1,4})$", n))[[1]]
  if (length(m) == 3) paste0(paste0(strsplit(m[3], "")[[1]], ".", collapse = ""), " ", m[2]) else n
}

# "PLoS neglected tropical diseases" -> "PLoS Neglected Tropical Diseases"
journal_case <- function(x) {
  small <- c("and", "of", "the", "in", "for", "on", "a", "an", "to")
  w <- strsplit(x %||% "", " ")[[1]]
  w <- vapply(seq_along(w), function(i) {
    s <- w[i]
    if (s != tolower(s)) return(s)                    # keep mSystems, PLoS, BMJ...
    if (i > 1 && s %in% small) return(s)
    paste0(toupper(substr(s, 1, 1)), substr(s, 2, nchar(s)))
  }, character(1))
  paste(w, collapse = " ")
}

details_string <- function(vol, iss, page) {
  out <- vol %||% ""
  if ((iss %||% "") != "") out <- paste0(out, "(", iss, ")")
  if ((page %||% "") != "") out <- if (out == "") page else paste0(out, ": ", page)
  out
}

# ---- PubMed ---------------------------------------------------------------

eutils <- function(tool, ...) {
  req <- request(paste0("https://eutils.ncbi.nlm.nih.gov/entrez/eutils/", tool, ".fcgi")) |>
    req_url_query(db = "pubmed", retmode = "json", tool = "jesser-lab-website", ...) |>
    req_retry(max_tries = 4, backoff = function(i) 2 * i) |>
    req_throttle(rate = 2)                              # stay well under 3 requests/second
  key <- Sys.getenv("NCBI_API_KEY")
  if (key != "") req <- req_url_query(req, api_key = key)
  resp_body_json(req_perform(req))
}

fetch_pubmed <- function(cfg) {
  ids <- unlist(eutils("esearch", term = cfg$pubmed_query, retmax = 500,
                       email = cfg$mailto %||% "")$esearchresult$idlist)
  if (length(ids) == 0) return(list())
  out <- list()
  for (chunk in split(ids, ceiling(seq_along(ids) / 100))) {
    res <- eutils("esummary", id = paste(chunk, collapse = ","), email = cfg$mailto %||% "")$result
    out <- c(out, res[chunk])
  }
  out
}

parse_pubmed <- function(summaries) {
  lapply(summaries, function(s) {
    ids <- s$articleids %||% list()
    get_id <- function(type) { for (i in ids) if (i$idtype == type) return(i$value); "" }
    types <- tolower(unlist(s$pubtype %||% list()))
    authors <- vapply(s$authors %||% list(), function(a) pubmed_name(a$name), character(1))
    list(
      title   = sub("\\.$", "", gsub("<[^>]+>", "", s$title %||% "")),
      authors = paste(authors, collapse = ", "),
      journal = journal_case(s$fulljournalname %||% s$source),
      year    = suppressWarnings(as.integer(substr(s$sortpubdate %||% s$pubdate %||% "", 1, 4))),
      details = details_string(s$volume, s$issue, s$pages %||% get_id("pii")),
      doi     = norm_doi(get_id("doi")),
      pmid    = as.character(s$uid %||% get_id("pubmed")),
      type    = if (any(grepl("preprint", types))) "preprint" else "journal-article"
    )
  })
}

# ---- ORCID + Crossref (alternative source) --------------------------------

fetch_orcid <- function(cfg) {
  request(sprintf("https://pub.orcid.org/v3.0/%s/works", trimws(cfg$orcid))) |>
    req_headers(Accept = "application/json") |>
    req_retry(max_tries = 3) |>
    req_perform() |>
    resp_body_json()
}

parse_orcid <- function(works_json) {
  lapply(works_json$group %||% list(), function(g) {
    s <- g$`work-summary`[[1]]
    doi <- ""
    for (id in s$`external-ids`$`external-id` %||% list())
      if (tolower(id$`external-id-type`) == "doi") { doi <- norm_doi(id$`external-id-value`); break }
    list(
      title   = s$title$title$value %||% "",
      journal = s$`journal-title`$value %||% "",
      year    = suppressWarnings(as.integer(s$`publication-date`$year$value %||% NA)),
      type    = s$type %||% "",
      doi     = doi,
      pmid    = ""
    )
  })
}

fetch_crossref <- function(doi, mailto) {
  resp <- request(paste0("https://api.crossref.org/works/", utils::URLencode(doi, reserved = TRUE))) |>
    req_url_query(mailto = mailto) |>
    req_retry(max_tries = 3) |>
    req_error(is_error = function(r) FALSE) |>
    req_perform()
  if (resp_status(resp) != 200) return(NULL)
  m <- resp_body_json(resp)$message
  authors <- vapply(m$author %||% list(), function(a)
    if (!is.null(a$family)) trimws(paste(initials(a$given %||% ""), a$family)) else (a$name %||% ""), character(1))
  list(
    title   = gsub("<[^>]+>", "", m$title[[1]] %||% ""),
    authors = paste(authors[authors != ""], collapse = ", "),
    journal = if (length(m$`container-title`) > 0) m$`container-title`[[1]] else "",
    details = details_string(m$volume, m$issue, m$page %||% m$`article-number`)
  )
}

# ---- merge ----------------------------------------------------------------

merge_works <- function(pubs, mss, works, cfg, crossref = fetch_crossref) {
  types    <- unlist(cfg$include_types %||% list("journal-article"))
  min_year <- cfg$min_year %||% 0
  skip_pm  <- as.character(unlist(cfg$exclude_pmids %||% list()))
  skip_doi <- norm_doi(unlist(cfg$exclude_dois %||% list()))
  changes  <- character(0)

  field <- function(name) vapply(pubs, function(p) as.character(p[[name]] %||% ""), character(1))
  next_rank <- as.integer(max(c(0, as.numeric(field("rank"))), na.rm = TRUE) + 1)

  # Oldest first, so newer papers end up with higher ranks
  works <- works[order(vapply(works, function(w) w$year %||% 0L, integer(1)))]

  for (w in works) {
    if (!(w$type %in% types)) next
    if (!is.na(w$year) && w$year < min_year) next
    if ((w$pmid %||% "") %in% skip_pm || (w$doi != "" && w$doi %in% skip_doi)) next

    dois <- norm_doi(field("doi")); pmids <- field("pmid")
    sims <- vapply(pubs, function(p) title_similarity(p$title, w$title), numeric(1))
    # Same paper with a reworded title: moderately similar title, same first
    # author, and published within a year of the listed one
    same_first <- vapply(pubs, function(p) first_author(p$authors) == first_author(w$authors %||% ""), logical(1))
    near_year  <- vapply(pubs, function(p) !is.na(w$year) && abs(as.numeric(p$year %||% 0) - w$year) <= 1, logical(1))
    hit <- which((w$doi != "" & dois == w$doi) |
                 ((w$pmid %||% "") != "" & pmids == w$pmid) |
                 (sims >= 0.75) |
                 (sims >= 0.45 & same_first & near_year))
    if (length(hit) > 0) {
      i <- hit[which.max(sims[hit])]
      for (f in c("doi", "pmid")) {
        if ((w[[f]] %||% "") != "" && (pubs[[i]][[f]] %||% "") == "") {
          pubs[[i]][[f]] <- w[[f]]
          changes <- c(changes, sprintf("Added %s: %s", toupper(f), pubs[[i]]$title))
        }
      }
      next
    }

    # New paper. ORCID works need Crossref for authors and details.
    if (is.null(w$authors) && w$doi != "") {
      cr <- crossref(w$doi, cfg$mailto %||% "")
      if (!is.null(cr)) w <- modifyList(w, cr[vapply(cr, function(v) v != "", logical(1))])
    }
    entry <- list(title = w$title, authors = w$authors %||% "", journal = w$journal %||% "",
                  year = w$year, details = w$details %||% "", doi = w$doi %||% "",
                  pmid = w$pmid %||% "", url = "", rank = next_rank, source = cfg$source %||% "pubmed")

    # Published manuscript? Keep its hand-written authors (with * and ⁺ markers)
    if (length(mss) > 0) {
      m_sim <- vapply(mss, function(m) title_similarity(m$title, entry$title), numeric(1))
      if (any(m_sim >= 0.75)) {
        j <- which.max(m_sim)
        entry$authors <- mss[[j]]$authors
        mss <- mss[-j]
        changes <- c(changes, paste("Moved from manuscripts:", entry$title))
      }
    }
    pubs[[length(pubs) + 1]] <- entry
    next_rank <- next_rank + 1L
    changes <- c(changes, paste("New paper:", entry$title))
  }
  list(pubs = pubs, mss = mss, changes = changes)
}

# ---- write YAML, keeping the comment header --------------------------------

write_with_header <- function(items, path) {
  lines  <- if (file.exists(path)) readLines(path, warn = FALSE, encoding = "UTF-8") else character(0)
  header <- character(0)
  for (l in lines) { if (grepl("^#", l) || l == "") header <- c(header, l) else break }
  body <- if (length(items) == 0) "[]\n" else as.yaml(items, indent.mapping.sequence = TRUE, line.sep = "\n")
  writeLines(enc2utf8(c(header, sub("\n$", "", body))), path, useBytes = TRUE)
}

# ---- main -----------------------------------------------------------------

main <- function() {
  cfg <- read_yml(cfg_path)
  src <- cfg$source %||% "pubmed"

  works <- tryCatch({
    if (src == "orcid") {
      if ((cfg$orcid %||% "") == "") { message("No ORCID iD set in ", cfg_path, "; skipping."); return(invisible()) }
      parse_orcid(fetch_orcid(cfg))
    } else {
      if ((cfg$pubmed_query %||% "") == "") { message("No pubmed_query set in ", cfg_path, "; skipping."); return(invisible()) }
      parse_pubmed(fetch_pubmed(cfg))
    }
  }, error = function(e) {
    message("Could not reach ", src, " (", conditionMessage(e), "). Leaving publications unchanged.")
    NULL
  })
  if (is.null(works)) return(invisible())

  pubs <- read_yml(pubs_path) %||% list()
  mss  <- if (file.exists(mss_path)) (read_yml(mss_path) %||% list()) else list()
  res  <- merge_works(pubs, mss, works, cfg)
  if (length(res$changes) == 0) {
    message("Publications are up to date (", length(works), " records checked).")
    return(invisible())
  }
  write_with_header(res$pubs, pubs_path)
  write_with_header(res$mss, mss_path)
  message(paste0(" - ", res$changes, collapse = "\n"))
}

if (sys.nframe() == 0) main()
