#!/usr/bin/env python3
"""Render both languages/themes in an isolated, temporary loopback preview.
No DevTools endpoint or existing browser profile is used. An iframe supplies a
real 320px layout viewport despite Chrome/macOS's 500px top-level minimum.
"""
from pathlib import Path
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlsplit
import hashlib
import html
import json
import re
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]
SITE = ROOT / 'site'
CHROME = Path('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
if not CHROME.is_file(): raise SystemExit('Google Chrome is required for these macOS render checks')
(ROOT / 'build').mkdir(exist_ok=True)
OUT = Path(tempfile.mkdtemp(prefix='website-render.', dir=ROOT / 'build'))
pages = [('zh-home', 'index.html'), ('en-home', 'en/index.html'),
         ('zh-cleanup', 'index.html'), ('en-cleanup', 'en/index.html')]
for language, prefix in [('zh', ''), ('en', 'en/')]:
    for slug in ['lock-dock-to-one-monitor', 'keep-mac-awake']:
        pages.append((language+'-'+slug, prefix+'guides/'+slug+'/index.html'))
sources = [SITE / relative for _, relative in pages] + [SITE / name for name in ['style.css', 'guides.css', 'app.js', 'favicon.svg', 'images/docklock-menu-zh.png', 'images/docklock-menu-en.png']]
before = {str(p.relative_to(SITE)): hashlib.sha256(p.read_bytes()).hexdigest() for p in sources}
previews = {}
files = {'/app.js': (SITE/'app.js', 'text/javascript'), '/style.css': (SITE/'style.css', 'text/css'), '/guides.css': (SITE/'guides.css', 'text/css'), '/favicon.svg': (SITE/'favicon.svg', 'image/svg+xml')}
for name in ['docklock-menu-zh.png', 'docklock-menu-en.png']:
    files['/images/'+name] = (SITE/'images'/name, 'image/png')
class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        route = urlsplit(self.path).path
        if route in previews: body, content_type = previews[route].encode(), 'text/html'
        elif route in files:
            file, content_type = files[route]; body = file.read_bytes()
        else:
            self.send_error(404); return
        self.send_response(200); self.send_header('Content-Type', content_type+'; charset=utf-8')
        self.send_header('Content-Length', str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *_): pass
server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
metrics = '''<script>window.addEventListener('load',()=>{const d=document.documentElement;parent.postMessage({tag:'docklock-preview',theme:d.dataset.theme,width:innerWidth,scrollWidth:d.scrollWidth,pressed:document.getElementById('theme-toggle').getAttribute('aria-pressed'),brokenImages:Array.from(document.images).filter(i=>!i.complete||i.naturalWidth===0).length},'*');});</script>'''
receiver = '''<script>window.addEventListener('message',e=>{const f=document.getElementById('preview');if(!f||e.source!==f.contentWindow||e.data.tag!=='docklock-preview')return;const d=document.documentElement;d.dataset.theme=e.data.theme;d.dataset.previewWidth=String(e.data.width);d.dataset.previewScrollWidth=String(e.data.scrollWidth);d.dataset.previewPressed=e.data.pressed;d.dataset.brokenImages=String(e.data.brokenImages);});</script>'''
results = []
try:
    for language, relative in pages:
        for theme in ['light', 'dark']:
            for viewport, width, height in [('desktop', 1440, 1050), ('mobile', 320, 940)]:
                label=f'{language}-{theme}-{viewport}';folder=OUT/label;folder.mkdir()
                source=(SITE/relative).read_text()
                setup=f'<script>localStorage.setItem("docklock-theme","{theme}");</script>'
                scroll = ('<script>window.addEventListener("load",()=>document.getElementById("cleanup").scrollIntoView({behavior:"instant"}));</script>'
                          if language.endswith('-cleanup') else '')
                source=source.replace('<head>','<head>'+setup,1).replace('</body>',metrics+scroll+'</body>',1)
                # 验证全部截图资产,不让折叠视口里的 lazy 图片跳过检查。
                source=source.replace('loading="lazy"', 'loading="eager"')
                bg='#0b1812' if theme=='dark' else '#f5f8f2'
                outer=f'<!doctype html><html lang="{language}"><head><meta charset="utf-8">{receiver}<style>body{{margin:0;background:{bg}}}iframe{{display:block;border:0;margin:0 auto;width:{width}px;height:{height}px}}</style></head><body><iframe id="preview" width="{width}" height="{height}" srcdoc="{html.escape(source,quote=True)}"></iframe></body></html>'
                previews['/__preview__/'+label]=outer
                image=OUT/f'{label}.png'
                window_width=width if viewport=='desktop' else 600
                args=[str(CHROME),'--headless=new','--no-first-run','--no-default-browser-check',f'--user-data-dir={folder/"profile"}','--disable-extensions','--disable-gpu','--hide-scrollbars',f'--window-size={window_width},{height}','--virtual-time-budget=2000','--dump-dom',f'--screenshot={image}',f'http://127.0.0.1:{server.server_port}/__preview__/{label}']
                p=subprocess.run(args,capture_output=True,text=True,timeout=40)
                (folder/'browser-stderr.log').write_text(p.stderr);(folder/'rendered.html').write_text(p.stdout)
                if p.returncode or not image.is_file(): raise SystemExit(f'Render failed for {label}; see {folder}')
                tag=re.search(r'<html\b[^>]*>',p.stdout)
                if not tag or f'data-theme="{theme}"' not in tag.group(): raise SystemExit(f'Theme initialization failed for {label}')
                if f'data-preview-pressed="{str(theme=="dark").lower()}"' not in tag.group(): raise SystemExit(f'ARIA state failed for {label}')
                if 'data-broken-images="0"' not in tag.group(): raise SystemExit(f'Image asset failed for {label}')
                actual=re.search(r'data-preview-width="(\d+)"',tag.group());scroll=re.search(r'data-preview-scroll-width="(\d+)"',tag.group())
                if not actual or not scroll or int(actual.group(1))!=width: raise SystemExit(f'Viewport metric failed for {label}')
                if int(scroll.group(1))>width+1: raise SystemExit(f'Horizontal overflow at {label}: {scroll.group(1)} > {width}')
                results.append({'language':language,'theme':theme,'viewport':viewport,'width':width,'horizontalOverflow':False,'screenshot':str(image)})
                print(f'PASS: {label}, actual {width}px viewport, theme/ARIA and no horizontal overflow; {image}',flush=True)
    after={str(p.relative_to(SITE)):hashlib.sha256(p.read_bytes()).hexdigest() for p in sources}
    if before!=after: raise SystemExit('Website source changed during rendering')
    (OUT/'render-results.json').write_text(json.dumps({'sourceSha256':after,'results':results},indent=2)+'\n')
    print('Render evidence:',OUT)
finally:
    server.shutdown();server.server_close()
