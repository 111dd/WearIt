#!/usr/bin/env python3
"""Checks whether candidate stores can be read by build_catalog.py, before adding them to stores.json.

For each base URL: robots.txt (and whether our user agent may read the site), the sitemaps it names,
a sample of page URLs, then a few product pages run through parse_product_page, and Shopify's
/products.json. Prints a short report; changes nothing.

Usage: python3 scripts/catalog/probe_stores.py https://www.example.co.il [more bases...]"""
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.robotparser

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_catalog as bc  # noqa: E402

PRODUCT_HINT = re.compile(r"/p\d|-p\d{5,}|/product|/products/|\.html$|/\d{6,}", re.I)


def status_of(url, accept="*/*"):
    try:
        return "ok", bc.fetch(url, accept=accept)
    except urllib.error.HTTPError as error:
        return f"HTTP {error.code} ({error.headers.get('Server', '?')})", ""
    except Exception as error:  # noqa: BLE001 - a probe reports every failure
        return f"{type(error).__name__}: {error}", ""


def probe(base):
    base = base.rstrip("/")
    parts = urllib.parse.urlparse(base)
    root = f"{parts.scheme}://{parts.netloc}"
    print(f"\n===== {base}")
    state, robots_text = status_of(f"{root}/robots.txt", "text/plain")
    print(f"robots.txt: {state}, {len(robots_text)} bytes")
    robots = urllib.robotparser.RobotFileParser()
    robots.parse(robots_text.splitlines())
    print(f"may read {base}/ : {robots.can_fetch(bc.USER_AGENT, base + '/')}")
    sitemaps = robots.site_maps() or [f"{root}/sitemap.xml"]
    print(f"sitemaps named: {len(sitemaps)} {sitemaps[:6]}")

    queue, pages, walked = list(sitemaps), [], 0
    while queue and walked < 8:
        sitemap = queue.pop(0)
        walked += 1
        state, body = status_of(sitemap, "application/xml,text/xml,*/*")
        children, entries = bc.sitemap_entries(body) if body else ([], [])
        print(f"  {sitemap[:110]}: {state}, {len(children)} child sitemaps, {len(entries)} pages")
        product_children = [c for c in children if bc.looks_like_product_sitemap(c)]
        if parts.path.strip("/"):
            scoped = [c for c in (product_children or children) if parts.path.strip("/").split("/")[0] in c]
            product_children = scoped or product_children
        queue = (product_children or children)[:6] + queue
        pages += [e for e in entries]
        time.sleep(0.5)
    urls = [u for u, _, _ in pages]
    candidates = [u for u in urls if PRODUCT_HINT.search(urllib.parse.urlparse(u).path)] or urls
    print(f"page URLs seen: {len(urls)}, product-looking: {len(candidates)}")
    for u in candidates[:5]:
        print(f"  e.g. {u[:140]}")

    step = max(1, len(candidates) // 4)
    for url in candidates[::step][:4]:
        allowed = robots.can_fetch(bc.USER_AGENT, url)
        state, page = status_of(url) if allowed else ("blocked by robots", "")
        item = bc.parse_product_page(page, url) if page else None
        if not item:
            print(f"  PAGE {url[:100]}: {state}, {len(page)} bytes, no product data"
                  f" (json-ld blocks: {len(list(bc.json_ld_blocks(page))) if page else 0})")
            continue
        brief = {k: item.get(k) for k in ("title", "brand", "color", "price", "originalPrice", "currency",
                                           "available", "gender", "categoryPath")}
        brief["images"] = len(item.get("images") or [])
        brief["sizes"] = (item.get("sizes") or [])[:8]
        print(f"  PAGE {url[:100]}: {json.dumps(brief, ensure_ascii=False)[:600]}")
        time.sleep(1)

    state, body = status_of(f"{root}/products.json?limit=3", "application/json")
    shopify = "no"
    if body:
        try:
            shopify = f"yes, {len(json.loads(body).get('products', []))} products in sample"
        except ValueError:
            pass
    print(f"shopify /products.json: {state}, {shopify}")


if __name__ == "__main__":
    for base in sys.argv[1:]:
        try:
            probe(base)
        except Exception as error:  # noqa: BLE001
            print(f"probe failed: {error}")
