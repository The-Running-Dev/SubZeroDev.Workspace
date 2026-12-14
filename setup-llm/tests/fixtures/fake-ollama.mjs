// A fake loopback Ollama for the Pester tests. Arguments: a log file, and
// `answer` or `hang`. It prints its port, then appends one JSON line for each
// request and one for each generation connection closed without an answer.
import { appendFileSync } from 'node:fs';
import http from 'node:http';

const [log, mode] = process.argv.slice(2);
const record = (entry) => appendFileSync(log, `${JSON.stringify(entry)}\n`);
const send = (response, body) => response.end(JSON.stringify(body));

const server = http.createServer((request, response) => {
  let text = '';
  request.setEncoding('utf8');
  request.on('data', (chunk) => { text += chunk; });
  request.on('end', () => {
    record({ path: request.url, body: text ? JSON.parse(text) : null });
    if (request.url === '/api/tags') {
      send(response, { models: [{ name: 'fake:1b', digest: 'abc123def456789' }] });
    } else if (mode === 'hang') {
      response.on('close', () => record({ closed: true }));
    } else {
      send(response, { done: true, done_reason: 'stop', message: { content: 'the answer ☃' } });
    }
  });
});
server.listen(0, '127.0.0.1', () => console.log(server.address().port));
