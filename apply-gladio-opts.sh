#!/usr/bin/env bash
# Apply Gladio command-transport optimizations to the cloned upstream tree.
set -euo pipefail

src_root="${1:?source root required}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
gladio_src="$src_root/gladio"

test -d "$gladio_src/src" || { echo "Gladio submodule missing at $gladio_src"; exit 1; }

install -m 644 "$script_dir/patches/gladio-main.c.new"       "$gladio_src/src/main.c"
install -m 644 "$script_dir/patches/gladio.h.new"           "$gladio_src/include/gladio.h"
install -m 644 "$script_dir/patches/gladio-gl_buffer.h.new" "$gladio_src/include/gl_buffer.h"
install -m 644 "$script_dir/patches/gladio-gl_buffer.c.new" "$gladio_src/src/gl_buffer.c"

python3 - "$gladio_src/src/gl_calls.c" <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
text = path.read_text()

def must_replace(old, new, label):
    global text
    if old not in text:
        if label == "drawarrays" and "hasUnboundClientAttribs" in text:
            print(f"skip {label}: already applied")
            return
        if "GLBuffer_invalidateIndexRangeCache" in text and label in ("bufferdata", "bufferstorage", "buffersubdata"):
            print(f"skip {label}: already applied")
            return
        raise SystemExit(f"gl_calls: failed to find block for {label}")
    text = text.replace(old, new, 1)
    print(f"applied {label}")

must_replace(
    "    buffer->usage = usage;\n    if (size > buffer->size || !buffer->mappedData) {",
    "    buffer->usage = usage;\n    GLBuffer_invalidateIndexRangeCache(buffer);\n    if (size > buffer->size || !buffer->mappedData) {",
    "bufferdata",
)
must_replace(
    """void glBufferStorage(GLenum target, GLsizeiptr size, const void* data, GLbitfield flags) {
    GL_CALL_LOCK();
    GLBuffer* buffer = GLBuffer_getBound(target);
    if (!buffer) {
        GL_CALL_UNLOCK();
        return;
    }
    
    ArrayBuffer_rewind(&outputBuffer);""",
    """void glBufferStorage(GLenum target, GLsizeiptr size, const void* data, GLbitfield flags) {
    GL_CALL_LOCK();
    GLBuffer* buffer = GLBuffer_getBound(target);
    if (!buffer) {
        GL_CALL_UNLOCK();
        return;
    }
    
    GLBuffer_invalidateIndexRangeCache(buffer);
    ArrayBuffer_rewind(&outputBuffer);""",
    "bufferstorage",
)
must_replace(
    """    if (!buffer || !buffer->mappedData) {
        GL_CALL_UNLOCK();
        return;
    }

    if (data) memcpy(buffer->mappedData + offset, data, size);""",
    """    if (!buffer || !buffer->mappedData) {
        GL_CALL_UNLOCK();
        return;
    }

    GLBuffer_invalidateIndexRangeCache(buffer);
    if (data) memcpy(buffer->mappedData + offset, data, size);""",
    "buffersubdata",
)
must_replace(
    """void glDrawArrays(GLenum mode, GLint first, GLsizei count) {
    GL_CALL_LOCK();
    flushMappedPersistentBuffers(first, count, NULL, GL_NONE, 0);
    ArrayBuffer_rewind(&outputBuffer);
    ArrayBuffer_putInt(&outputBuffer, mode);
    ArrayBuffer_putInt(&outputBuffer, first);
    ArrayBuffer_putInt(&outputBuffer, count);
    writeUnboundVertexArrays(first, count, NULL, GL_NONE, 0);
    gl_send(currentGLContext->serverRing, REQUEST_CODE_GL_DRAW_ARRAYS, outputBuffer.buffer, outputBuffer.size);
    GL_CALL_UNLOCK();
}""",
    """static int hasUnboundClientAttribs(void) {
    GLClientState* cs = currentGLContext->clientState;
    for (int i = 0; i < cs->vao->maxEnabledAttribs; i++) {
        if (cs->vao->attribs[i].state && cs->vao->attribs[i].pointer)
            return 1;
    }
    return 0;
}

void glDrawArrays(GLenum mode, GLint first, GLsizei count) {
    GL_CALL_LOCK();
    flushMappedPersistentBuffers(first, count, NULL, GL_NONE, 0);
    ArrayBuffer_rewind(&outputBuffer);
    ArrayBuffer_putInt(&outputBuffer, mode);
    GLint wireFirst = hasUnboundClientAttribs() ? 0 : first;
    ArrayBuffer_putInt(&outputBuffer, wireFirst);
    ArrayBuffer_putInt(&outputBuffer, count);
    writeUnboundVertexArrays(first, count, NULL, GL_NONE, 0);
    gl_send(currentGLContext->serverRing, REQUEST_CODE_GL_DRAW_ARRAYS, outputBuffer.buffer, outputBuffer.size);
    GL_CALL_UNLOCK();
}""",
    "drawarrays",
)
must_replace(
    """void glDrawArraysInstanced(GLenum mode, GLint first, GLsizei count, GLsizei instancecount) {
    GL_CALL_LOCK();
    flushMappedPersistentBuffers(first, count, NULL, GL_NONE, 0);
    ArrayBuffer_rewind(&outputBuffer);
    ArrayBuffer_putInt(&outputBuffer, mode);
    ArrayBuffer_putInt(&outputBuffer, first);
    ArrayBuffer_putInt(&outputBuffer, count);
    ArrayBuffer_putInt(&outputBuffer, instancecount);
    writeUnboundVertexArrays(first, count, NULL, GL_NONE, 0);
    gl_send(currentGLContext->serverRing, REQUEST_CODE_GL_DRAW_ARRAYS_INSTANCED, outputBuffer.buffer, outputBuffer.size);
    GL_CALL_UNLOCK();
}""",
    """void glDrawArraysInstanced(GLenum mode, GLint first, GLsizei count, GLsizei instancecount) {
    GL_CALL_LOCK();
    flushMappedPersistentBuffers(first, count, NULL, GL_NONE, 0);
    ArrayBuffer_rewind(&outputBuffer);
    ArrayBuffer_putInt(&outputBuffer, mode);
    GLint wireFirst = hasUnboundClientAttribs() ? 0 : first;
    ArrayBuffer_putInt(&outputBuffer, wireFirst);
    ArrayBuffer_putInt(&outputBuffer, count);
    ArrayBuffer_putInt(&outputBuffer, instancecount);
    writeUnboundVertexArrays(first, count, NULL, GL_NONE, 0);
    gl_send(currentGLContext->serverRing, REQUEST_CODE_GL_DRAW_ARRAYS_INSTANCED, outputBuffer.buffer, outputBuffer.size);
    GL_CALL_UNLOCK();
}""",
    "drawarraysinstanced",
)
path.write_text(text)
print("gl_calls.c edits complete")
PY

grep -q 'hasUnboundClientAttribs' "$gladio_src/src/gl_calls.c"
grep -q 'packFromMin' "$gladio_src/src/main.c"
grep -q 'Single-transaction write' "$gladio_src/include/gladio.h"
grep -q 'idxCacheValid' "$gladio_src/include/gl_buffer.h"
grep -q 'getRangeIndicesCached' "$gladio_src/src/main.c"
grep -q 'GLBuffer_invalidateIndexRangeCache' "$gladio_src/src/gl_calls.c"

echo "Gladio client optimizations applied"

renderer_src="$src_root/app/app/src/main/cpp/gladiorenderer"
python3 - "$renderer_src/src/request_handler.c" <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
text = path.read_text()
if "ArrayBuffer_getBytes(&context->inputBuffer, imageSize)" in text and "RING_READ_BEGIN" not in text:
    print("server texture batch already applied")
else:
    text = text.replace(
        "void* imageData = NULL;\n            RING_READ_BEGIN(context->serverRing, imageData, imageSize);",
        "void* imageData = imageSize > 0 ? ArrayBuffer_getBytes(&context->inputBuffer, imageSize) : NULL;")
    text = text.replace(
        "void* imageData = NULL;\n        RING_READ_BEGIN(context->serverRing, imageData, imageSize);",
        "void* imageData = imageSize > 0 ? ArrayBuffer_getBytes(&context->inputBuffer, imageSize) : NULL;")
    text = text.replace(
        "void* pixels = NULL;\n    RING_READ_BEGIN(context->serverRing, pixels, imageSize);",
        "void* pixels = imageSize > 0 ? ArrayBuffer_getBytes(&context->inputBuffer, imageSize) : NULL;")
    lines = [ln for ln in text.splitlines(True) if "RING_READ_END(context->serverRing);" not in ln]
    path.write_text("".join(lines))
    print("server texture batch applied")
text = path.read_text()
if "ArrayBuffer_getBytes(&context->inputBuffer, imageSize)" not in text:
    raise SystemExit("texture batch server marker missing")
if "RING_READ_BEGIN" in text:
    raise SystemExit("RING_READ_BEGIN still present")
print("  - Texture metadata+payload single transaction (client+server)")
PY
