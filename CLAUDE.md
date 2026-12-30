# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

relaton-data-gb crawls the Chinese national standards catalogue on
openstd.samr.gov.cn into `data/*.yaml` Relaton records, builds the structured
`Pubid::Gb` index over them, and publishes the machine index on GitHub Pages —
the relaton#206 shape (manifest + per-query shards served by the shared
`relaton/support` data-deploy workflow).

## Architecture

- `lib/gb_fetcher.rb` — the fetcher. `Catalog` enumerates the openstd
  `std_list` payload pages by `p.p1` type (1 mandatory GB, 2 recommended
  GB/T, 3 guidance GB/Z) and turns each result row into a
  `Relaton::Gb::Hit` (hcno, code, status, release date) — the same columns
  `GbScraper.scrape_page` reads. `Build` fetches each hit's detail page
  through `Hit#item`, i.e. the gem's `Relaton::Gb::GbScraper.scrape_doc`
  (per-page parsing lives in the gem), in a bounded worker pool, clears
  `fetched`, and writes one YAML per document. `Indexer` keys each document by
  its `Pubid::Gb::Identifier` in `index-v2.yaml`.
- `lib/gb_fetcher/mohurd.rb` / `ebook.rb` / `official.rb` / `official_build.rb`
  — the second source: engineering-construction standards (GB/GB-T/GB-Z
  5xxxx), which openstd excludes, from the official sources.
  `Mohurd` walks the 住房和城乡建设部 标准公告 archive (`/gongkai/fdzdgknr/bzgg/`,
  through the page's unit-build API, ~164 listing pages) and parses each
  national-standard notice article (number, name, 公告号, 发文日期, 实施日期,
  portal URL). `Ebook` walks 国标电子书库 (ebook.chinabuilding.com.cn, 中国建筑
  标准设计研究院) by 编号 (`GB5`, `GB/T5`), which covers the catalogue including
  superseded editions and pre-2000 standards, with 发布日期/实施日期/废止日期
  and 现行/废止 status. `Official` reconciles the two into one record per base
  designation (current edition preferred; edition note as secondary
  docidentifier) and builds the `Relaton::Gb::ItemData`; `OfficialBuild.run`
  writes `data/gb-<n>-<year>.yaml` and indexes it. The full crawl runs it
  before openstd and keeps its records from the prune.
- `crawler.rb` — the entry point the shared crawler workflow runs; deletes
  `index-v*.{yaml,zip}` (never `data/`), runs `OfficialBuild.run` then
  `Build.run(prune: true, index: index, keep: official_paths)`. A partial
  crawl (`--types`/`--limit`) walks openstd only. Accepts `--types=1,2,3`,
  `--limit=N`, `--workers=N` for partial crawls.
- `check_data.rb` — round-trip validator over `data/` through
  `Relaton::Gb::Item` (run by check_data.yml).
- `.github/workflows/` — Cimas-synced fleet templates: `crawler.yml` (daily
  14:37 UTC + dispatch), `deploy.yml` (publishes Pages after a crawl),
  `check-index.yml` (PR-time build, no Pages), `check_data.yml`,
  `keep-alive.yml`. Per-repo branding lives in relaton/support's
  `data-index/configs.yml` — never in these files.

## GB-specific notes

- `INDEXFILE` here is the local `GbFetcher::INDEXFILE` (`index-v2`) until the
  gem gains `Relaton::Gb::INDEXFILE` (the `relaton index --pubid-flavor gb`
  build reads that constant). The data repo writes `index-v2.yaml` either way.
- `fetched` is cleared before writing: a daily crawl must leave an unchanged
  record byte for byte (same rule as relaton-data-niso).
- Prune deletes stale files only after a crawl wrote >= 90% of the corpus,
  so a partial/`--limit` crawl leaves `data/` untouched.
- The `T/` group standards (ttbz.org.cn) are out of scope for this crawler:
  the portal serves a bot challenge to non-browser clients.
- The engineering-construction records carry the base designation as the
  primary docidentifier (`GB 50016-2014`; pubid cannot parse the edition
  note) and the printed designation (`GB 50016-2014（2018年版）`) as a
  secondary one. Their `ext.gbtype.topic` is `engineering-and-construction`;
  the record's source URL is the 住房和城乡建设部 标准公告 notice when one
  announces the edition, else the 国标电子书库 detail page (pre-2000
  standards). Status is `activated`/`obsoleted` from the e-book catalogue;
  dates are `published`, `implemented` and (when withdrawn) `obsoleted`.
- `spec/gb_fetcher/build_spec.rb` uses a fixture scraper because the real
  `GbScraper.scrape_doc` hits the network; the scraper always returns the
  recorded GB/T 5606.1-2004 page.

## Commands

- `bundle install`
- `bundle exec rspec`
- `bundle exec ruby crawler.rb` — full crawl + index build (hours; the
  workflow runs it, you usually don't want to)
- `bundle exec ruby crawler.rb --types=3 --limit=50` — partial crawl
- `bundle exec ruby check_data.rb`
