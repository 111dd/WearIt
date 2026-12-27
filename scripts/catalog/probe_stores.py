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


def shopify_scan(base, max_pages=120):
    """Pages through /products.json and summarizes what build_catalog would store for the app."""
    from collections import Counter
    base = base.rstrip("/")
    print(f"\n===== shopify scan {base}")
    cache, fetch = {}, bc.fetch

    def cached(url, accept="*/*"):
        if url not in cache:
            cache[url] = fetch(url, accept=accept)
        return cache[url]

    bc.fetch = cached
    started, total, pages = time.time(), 0, 0
    options, types, vendors, tags = Counter(), Counter(), Counter(), Counter()
    for page in range(1, max_pages + 1):
        state, body = status_of(f"{base}/products.json?limit=250&page={page}", "application/json")
        if not body:
            print(f"page {page}: {state}")
            break
        batch = json.loads(body).get("products") or []
        if not batch:
            break
        pages, total = page, total + len(batch)
        for item in batch:
            options.update(o.get("name", "") for o in item.get("options", []))
            types[item.get("product_type") or ""] += 1
            vendors[item.get("vendor") or ""] += 1
            if isinstance(item.get("tags"), list):
                tags.update(item["tags"])
        time.sleep(1)
    print(f"products: {total} in {pages} pages, {round(time.time() - started)} s")
    print(f"options: {options.most_common(8)}")
    print(f"product types: {types.most_common(30)}")
    print(f"vendors: {vendors.most_common(15)}")
    print(f"tags: {tags.most_common(60)}")
    products = bc.shopify_products({"id": "probe", "base": base, "delaySeconds": 0}, []) or []
    bc.fetch = fetch
    genders, reasons = Counter(), Counter()
    for p in products:
        genders[p.get("gender")] += 1
        reasons[bc.unusable_reason(p)] += 1
    print(f"stored by build_catalog: {len(products)}; gender guesses: {genders.most_common()}")
    print(f"unusable reasons: {reasons.most_common()}")
    step = max(1, len(products) // 5)
    for p in products[::step][:5]:
        print("  ITEM " + json.dumps({k: p.get(k) for k in ("title", "brand", "color", "sizes", "inStockSizes", "price",
                                                          "originalPrice", "gender", "categoryPath", "available")},
                                      ensure_ascii=False)[:700] + f" images={len(p.get('images') or [])}")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--shopify"]:
        for base in sys.argv[2:]:
            shopify_scan(base)
        sys.exit(0)
    for base in sys.argv[1:]:
        try:
            probe(base)
        except Exception as error:  # noqa: BLE001
            print(f"probe failed: {error}")


def shopify_scan(base, max_pages=120):
    """Pages through /products.json like build_catalog does and summarizes what the app would get."""
    from collections import Counter
    base = base.rstrip("/")
    print(f"\n===== shopify scan {base}")
    started, total, pages, last = time.time(), 0, 0, None
    options, types, vendors, tags, genders, reasons = (Counter() for _ in range(6))
    store = {"id": "probe", "base": base, "delaySeconds": 1.0}
    for page in range(1, max_pages + 1):
        state, body = status_of(f"{base}/products.json?limit=250&page={page}", "application/json")
        if not body:
            print(f"page {page}: {state}")
            break
        batch = json.loads(body).get("products") or []
        if not batch:
            break
        pages, total = page, total + len(batch)
        for item in batch:
            options.update(o.get("name", "") for o in item.get("options", []))
            types[item.get("product_type") or ""] += 1
            vendors[item.get("vendor") or ""] += 1
            tags.update((item.get("tags") or [])[:8] if isinstance(item.get("tags"), list) else [])
        last = batch[0]
        time.sleep(1)
    print(f"products: {total} in {pages} pages, {round(time.time() - started)} s")
    print(f"options: {options.most_common(8)}")
    print(f"product types: {types.most_common(25)}")
    print(f"vendors: {vendors.most_common(15)}")
    print(f"tags: {tags.most_common(40)}")
    # The real mapping of the first 3 pages, as build_catalog stores it.
    orig = bc.shopify_products
    sample = []
    try:
        data_pages = 3
        store_small = dict(store)
        import types as _t  # noqa: F401
        for page in range(1, data_pages + 1):
            pass
        products = orig(store_small, [])[:750] if total <= 2500 else None
    except Exception as error:  # noqa: BLE001
        products = None
        print(f"mapping failed: {error}")
    if products:
        for p in products:
            p.setdefault("currency", "ILS")
            genders[p.get("gender")] += 1
            reasons[bc.unusable_reason(p)] += 1
        sample = products[:3]
        print(f"gender guesses: {genders.most_common()}")
        print(f"unusable reasons: {reasons.most_common()}")
        for p in sample:
            print("  ITEM " + json.dumps({k: p.get(k) for k in ("title", "brand", "color", "sizes", "inStockSizes", "price",
                                                              "originalPrice", "gender", "categoryPath", "available")},
                                          ensure_ascii=False)[:700] + f" images={len(p.get('images') or [])}")
    elif last:
        print("  RAW " + json.dumps({k: last.get(k) for k in ("title", "vendor", "product_type", "tags", "options")},
                                     ensure_ascii=False)[:900])


if __name__ == "__main__":
    if sys.argv[1:2] == ["--shopify"]:
        for base in sys.argv[2:]:
            shopify_scan(base)
        sys.exit(0)
    for base in sys.argv[1:]:
        try:
            probe(base)
        except Exception as error:  # noqa: BLE001
            print(f"probe failed: {error}")
