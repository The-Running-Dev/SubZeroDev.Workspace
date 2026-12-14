// Does a request to loopback go through a proxy named in the environment?
// Starts a target and a counting proxy on 127.0.0.1, then reruns this file as
// a client in a child process whose environment sets HTTP_PROXY, http_proxy
// and HTTPS_PROXY to the proxy, with NO_PROXY empty, before Node starts. The
// client requests the target four ways: node:http's global agent, a new
// http.Agent(), a new http.Agent({ proxyEnv: {} }), and fetch.
// Usage: node check-proxy.mjs. It prints, per case, how each client's request
// travelled and how many requests reached the proxy. It asserts nothing.
import http from 'node:http';
import { execFile } from 'node:child_process';
import { fileURLToPath } from 'node:url';

if (process.argv[2] === '--client') {
  const port = Number(process.argv[3]);
  const viaHttp = (agent) => new Promise((resolve) => {
    const req = http.request({ host: '127.0.0.1', port, path: '/api/tags', ...(agent === undefined ? {} : { agent }) }, (res) => {
      let body = '';
      res.on('data', (d) => { body += d; });
      res.on('end', () => resolve(body === 'via-proxy' ? 'PROXIED' : 'direct'));
    });
    req.on('error', (e) => resolve(`error ${e.code}`));
    req.end();
  });
  const viaFetch = async () => {
    try { return (await (await fetch(`http://127.0.0.1:${port}/api/tags`)).text()) === 'via-proxy' ? 'PROXIED' : 'direct'; }
    catch (e) { return `error ${e.cause?.code ?? e.message}`; }
  };
  const result = {
    globalAgent: await viaHttp(undefined),
    newAgent: await viaHttp(new http.Agent()),
    proxyEnvEmpty: await viaHttp(new http.Agent({ proxyEnv: {} })),
    fetch: await viaFetch(),
  };
  console.log(JSON.stringify(result));
} else {
  let proxyHits = 0;
  const target = http.createServer((q, s) => s.end('direct'));
  const proxy = http.createServer((q, s) => { proxyHits += 1; s.end('via-proxy'); });
  proxy.on('connect', (q, sock) => { proxyHits += 1; sock.end(); });
  await new Promise((r) => target.listen(0, '127.0.0.1', r));
  await new Promise((r) => proxy.listen(0, '127.0.0.1', r));
  const p = `http://127.0.0.1:${proxy.address().port}`;
  const cases = [
    ['proxy variables only', {}, []],
    ['NODE_USE_ENV_PROXY=1', { NODE_USE_ENV_PROXY: '1' }, []],
    ['--use-env-proxy', {}, ['--use-env-proxy']],
    ['NODE_USE_ENV_PROXY=1, NO_PROXY=*', { NODE_USE_ENV_PROXY: '1', NO_PROXY: '*', no_proxy: '*' }, []],
  ];
  console.log(`node ${process.version}`);
  for (const [name, extra, flags] of cases) {
    const env = { ...process.env, HTTP_PROXY: p, http_proxy: p, HTTPS_PROXY: p, https_proxy: p, NO_PROXY: '', no_proxy: '', ...extra };
    delete env.NODE_OPTIONS;
    const before = proxyHits;
    const out = await new Promise((resolve) => {
      execFile(process.execPath, [...flags, fileURLToPath(import.meta.url), '--client', String(target.address().port)], { env },
        (e, stdout, stderr) => resolve(stdout.trim() || stderr.trim()));
    });
    console.log(`${name.padEnd(34)} ${out}  proxy requests: ${proxyHits - before}`);
  }
  target.close();
  proxy.close();
}
