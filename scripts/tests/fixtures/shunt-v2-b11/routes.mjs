// Offline Xray RoutingService/TestRoute. Exercise IP, port, layer 4, protocol
// and inboundTag, including cases the domain-only xapi-tool CLI cannot send.
import http2 from 'node:http2';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const varint = n => {
  const a = [];
  while (n > 127) { a.push(128 | (n & 127)); n >>>= 7; }
  return Buffer.from([...a, n]);
};
const bytes = (field, data) => {
  const body = Buffer.from(data);
  return Buffer.concat([varint(field * 8 + 2), varint(body.length), body]);
};
const number = (field, value) => Buffer.concat([varint(field * 8), varint(value)]);

function encode(query) {
  const fields = [bytes(1, query.inbound), number(2, query.network === 'udp' ? 3 : 2), number(6, query.port)];
  if (query.ipHex) fields.push(bytes(4, Buffer.from(query.ipHex, 'hex')));
  if (query.domain) fields.push(bytes(7, query.domain));
  if (query.protocol) fields.push(bytes(8, query.protocol));
  const request = Buffer.concat([bytes(1, Buffer.concat(fields)), bytes(2, 'outbound')]);
  const frame = Buffer.alloc(5);
  frame.writeUInt32BE(request.length, 1);
  return Buffer.concat([frame, request]);
}

function decode(data) {
  assert.equal(data[0], 0);
  assert.equal(data.readUInt32BE(1), data.length - 5);
  // Only field 12 (outbound tag) is requested.
  assert.equal(data[5], 12 * 8 + 2);
  assert.equal(data[6], data.length - 7);
  return data.subarray(7).toString();
}

const session = http2.connect('http://127.0.0.1:10085');
try {
  const decisions = [];
  for (const query of JSON.parse(readFileSync(0, 'utf8'))) {
    const stream = session.request({
      ':method': 'POST', ':path': '/xray.app.router.command.RoutingService/TestRoute',
      'content-type': 'application/grpc', 'te': 'trailers',
    });
    let status;
    const chunks = [];
    stream.on('trailers', headers => { status = headers['grpc-status']; });
    stream.end(encode(query));
    for await (const chunk of stream) chunks.push(chunk);
    assert.equal(status, '0', 'gRPC status for ' + query.name);
    const actual = decode(Buffer.concat(chunks));
    assert.equal(actual, query.expected, query.name);
    decisions.push([query.name, actual]);
  }
  process.stdout.write(JSON.stringify(decisions));
} finally {
  session.close();
}
