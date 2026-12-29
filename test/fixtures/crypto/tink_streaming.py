"""Compares Quizmo's streaming encryption with Google Tink (pip install tink).

  python tink_streaming.py write <file>   writes tink_streaming.json with Tink
  python tink_streaming.py check <file>   lets Tink open what Quizmo wrote
"""
import base64, io, json, sys
import tink
from tink import cleartext_keyset_handle, streaming_aead
from tink.proto import aes_gcm_hkdf_streaming_pb2 as pb, common_pb2, tink_pb2

streaming_aead.register()


def primitive(key, segment):
    message = pb.AesGcmHkdfStreamingKey(version=0, key_value=key)
    message.params.ciphertext_segment_size = segment
    message.params.derived_key_size = 32
    message.params.hkdf_hash_type = common_pb2.SHA256
    keyset = tink_pb2.Keyset(primary_key_id=1)
    entry = keyset.key.add()
    entry.key_id = 1
    entry.status = tink_pb2.ENABLED
    entry.output_prefix_type = tink_pb2.RAW
    entry.key_data.type_url = "type.googleapis.com/google.crypto.tink.AesGcmHkdfStreamingKey"
    entry.key_data.value = message.SerializeToString()
    entry.key_data.key_material_type = tink_pb2.KeyData.SYMMETRIC
    handle = cleartext_keyset_handle.read(
        tink.BinaryKeysetReader(keyset.SerializeToString()))
    return handle.primitive(streaming_aead.StreamingAead)


class Sink(io.BytesIO):
    def close(self):
        self.result = self.getvalue()
        super().close()


mode, path = sys.argv[1:]
b64, raw = base64.b64encode, base64.b64decode
if mode == "write":
    cases = []
    key = bytes(range(32))
    # Clear bytes are i * 7 % 256. Empty, one byte, exactly one segment, one
    # byte more, several segments, exactly several, and the real size.
    for segment, length in [(256, 0), (256, 1), (256, 200), (256, 201),
                            (256, 1000), (256, 680), (65536, 70000)]:
        clear = bytes(i * 7 % 256 for i in range(length))
        sink = Sink()
        with primitive(key, segment).new_encrypting_stream(sink, b"context") as out:
            out.write(clear)
        cases.append({"segment": segment, "length": length,
                      "sealed": b64(sink.result).decode()})
    with open(path, "w", newline="\n") as file:
        json.dump({"key": b64(key).decode(), "context": "context",
                   "cases": cases}, file, indent=1)
        file.write("\n")
else:
    data = json.load(open(path))
    for case in data["cases"]:
        source = io.BytesIO(raw(case["sealed"]))
        with primitive(raw(data["key"]), case["segment"]).new_decrypting_stream(
                source, data["context"].encode()) as stream:
            clear = stream.read()
        assert clear == bytes(i * 7 % 256 for i in range(case["length"])), case["length"]
    print("Tink opened", len(data["cases"]), "files of Quizmo")
