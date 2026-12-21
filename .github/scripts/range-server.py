"""Serves a folder on 127.0.0.1:8765 with byte ranges, as YouTube's file servers do (CI only)."""
import http.server
import os
import re
import sys
import threading
import time
import urllib.parse

# KTUBE_THROTTLE=1: like YouTube's file servers, a single answer goes on at
# about 32 KB/s once it has sent 12 MB. KTUBE_SERVER_LOG: one line per request.
THROTTLE = os.environ.get('KTUBE_THROTTLE') == '1'
LOG = os.environ.get('KTUBE_SERVER_LOG')


# /hang/<file>: the first request for that file waits 12 s before it
# answers; /stall/<file>: the first sends half, then stops for 12 s. Every
# later request answers at once (for KTube's loader test).
SEEN = set()
SEEN_LOCK = threading.Lock()


class Handler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        began = time.time()
        parsed = urllib.parse.urlparse(self.path)
        trick = None
        url_path = parsed.path
        for name in ('hang', 'stall'):
            if url_path.startswith(f'/{name}/'):
                trick = name
                url_path = url_path[len(name) + 1:]
        if trick:
            key = (trick, url_path)
            with SEEN_LOCK:
                first = key not in SEEN
                SEEN.add(key)
            if not first:
                trick = None
        if trick == 'hang':
            time.sleep(12)
        path = self.translate_path(url_path)
        if not os.path.isfile(path):
            return self.send_error(404)
        size = os.path.getsize(path)
        header = self.headers.get('Range', '')
        query = urllib.parse.parse_qs(parsed.query).get('range', [''])[0]
        match = re.match(r'bytes=(\d+)-(\d*)', header)
        qmatch = re.match(r'(\d+)-(\d+)', query)
        if qmatch:
            # YouTube's own way: the range in the address, answered with 200.
            start, end = int(qmatch.group(1)), int(qmatch.group(2))
        elif match:
            start, end = int(match.group(1)), int(match.group(2) or size - 1)
        else:
            start, end = 0, size - 1
        end = min(end, size - 1)
        self.send_response(206 if match and not qmatch else 200)
        self.send_header('Content-Type', 'video/mp4')
        self.send_header('Accept-Ranges', 'bytes')
        self.send_header('Content-Length', str(end - start + 1))
        if match and not qmatch:
            self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
        self.end_headers()
        sent = 0
        try:
            with open(path, 'rb') as f:
                f.seek(start)
                left = end - start + 1
                while left > 0:
                    chunk = f.read(min(left, 1 << 15))
                    if not chunk:
                        break
                    if trick == 'stall' and sent + len(chunk) > (end - start + 1) // 2:
                        self.wfile.flush()
                        time.sleep(12)
                        trick = None
                    self.wfile.write(chunk)
                    sent += len(chunk)
                    left -= len(chunk)
                    if THROTTLE and sent > 12_000_000:
                        time.sleep(len(chunk) / 32_000)
        except (BrokenPipeError, ConnectionResetError):
            pass
        if LOG:
            with open(LOG, 'a') as out:
                out.write(f"{began:.2f} {os.path.basename(path)} range-header={header or '-'} range-param={query or '-'} asked={end - start + 1} sent={sent} took={time.time() - began:.2f}s\n")


os.chdir(sys.argv[1])
http.server.ThreadingHTTPServer(('127.0.0.1', 8765), Handler).serve_forever()
