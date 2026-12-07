#include <sys/socket.h>
#include <sys/un.h>
#include <errno.h>
#include <sys/mman.h>

#include "gladio.h"
#include "gl_context.h"
#include "gl_buffer.h"

int serverFd = -1;
ArrayBuffer outputBuffer = {0};
ArrayBuffer inputBuffer = {0};
SparseArray glxContexts = {0};
thread_local GLContext* currentGLContext = NULL;

static SparseArray cachedStrings = {0};

char* getCachedString(int name) {
    return SparseArray_get(&cachedStrings, name);
}

char* putCachedString(int name, char* string, int length) {
    char* cachedString = malloc(length + 1);
    memcpy(cachedString, string, length);
    cachedString[length] = '\0';
    SparseArray_put(&cachedStrings, name, cachedString);
    return cachedString;
}

void getRangeIndices(const void* indices, GLsizei count, GLenum indexType, GLint basevertex, GLuint* range) {
    range[0] = INT32_MAX;
    range[1] = 0;
    if (!indices || count <= 0) {
        range[0] = 0;
        range[1] = 0;
        return;
    }
    switch (indexType) {
        case GL_UNSIGNED_BYTE: {
            GLubyte* values = (GLubyte*)indices;
            for (int i = 0; i < count; i++) {
                range[0] = MIN(values[i] + basevertex, range[0]);
                range[1] = MAX(values[i] + basevertex, range[1]);
            }
            break;
        }
        case GL_UNSIGNED_SHORT: {
            GLushort* values = (GLushort*)indices;
            for (int i = 0; i < count; i++) {
                range[0] = MIN(values[i] + basevertex, range[0]);
                range[1] = MAX(values[i] + basevertex, range[1]);
            }
            break;
        }
        case GL_UNSIGNED_INT: {
            GLuint* values = (GLuint*)indices;
            for (int i = 0; i < count; i++) {
                range[0] = MIN(values[i] + basevertex, range[0]);
                range[1] = MAX(values[i] + basevertex, range[1]);
            }
            break;
        }
        default:
            range[0] = 0;
            range[1] = 0;
            break;
    }
}

/* Cached variant for ELEMENT_ARRAY_BUFFER draws. */
void getRangeIndicesCached(GLBuffer* ebo, const void* indices, GLsizei count,
                           GLenum indexType, GLint basevertex, GLuint* range) {
    if (ebo && ebo->idxCacheValid &&
        ebo->idxCachePtr == indices &&
        ebo->idxCacheCount == count &&
        ebo->idxCacheType == indexType &&
        ebo->idxCacheBase == basevertex) {
        range[0] = ebo->idxCacheMin;
        range[1] = ebo->idxCacheMax;
        return;
    }

    getRangeIndices(indices, count, indexType, basevertex, range);

    if (ebo) {
        ebo->idxCachePtr = indices;
        ebo->idxCacheCount = count;
        ebo->idxCacheType = indexType;
        ebo->idxCacheBase = basevertex;
        ebo->idxCacheMin = range[0];
        ebo->idxCacheMax = range[1];
        ebo->idxCacheValid = 1;
    }
}

void writeUnboundVertexArrays(GLint first, GLsizei count, const void* indices, GLenum indexType, GLint basevertex) {
    GLClientState* clientState = currentGLContext->clientState;
    if (indexType != GL_NONE) {
        GLBuffer* elementArrayBuffer = GLBuffer_getBound(GL_ELEMENT_ARRAY_BUFFER);
        GLuint range[2] = {0, 0};
        int indexSize = sizeofGLType(indexType);
        int hasRange = 0;

        if (elementArrayBuffer) {
            ArrayBuffer_putInt(&outputBuffer, (uint64_t)indices);
            indices = elementArrayBuffer->mappedData + (uint64_t)indices;
        } else {
            getRangeIndicesCached(elementArrayBuffer, indices, count, indexType, basevertex, range);
            hasRange = 1;
            GLuint minV = range[0];
            if (minV > 0) {
                char* rebased = malloc((size_t)count * indexSize);
                if (rebased) {
                    for (int j = 0; j < count; j++) {
                        switch (indexType) {
                            case GL_UNSIGNED_BYTE:
                                ((GLubyte*)rebased)[j] = (GLubyte)(((GLubyte*)indices)[j] + basevertex - minV);
                                break;
                            case GL_UNSIGNED_SHORT:
                                ((GLushort*)rebased)[j] = (GLushort)(((GLushort*)indices)[j] + basevertex - minV);
                                break;
                            case GL_UNSIGNED_INT:
                                ((GLuint*)rebased)[j] = ((GLuint*)indices)[j] + basevertex - minV;
                                break;
                        }
                    }
                    ArrayBuffer_putBytes(&outputBuffer, rebased, count * indexSize);
                    free(rebased);
                } else {
                    ArrayBuffer_putBytes(&outputBuffer, indices, count * indexSize);
                }
            } else {
                ArrayBuffer_putBytes(&outputBuffer, indices, count * indexSize);
            }
        }

        int vtxCount = 0;
        GLuint minV = 0;
        int packFromMin = !elementArrayBuffer;
        for (int i = 0, j, index; i < clientState->vao->maxEnabledAttribs; i++) {
            if (clientState->vao->attribs[i].state && clientState->vao->attribs[i].pointer) {
                bool legacyEnabledWithProgram = clientState->vao->attribs[i].state == VERTEX_ATTRIB_LEGACY_ENABLED && clientState->program > 0;
                short stride = clientState->vao->attribs[i].stride;

                if (clientState->vao->attribs[i].state == VERTEX_ATTRIB_ENABLED || legacyEnabledWithProgram) {
                    if (vtxCount == 0) {
                        if (!hasRange) {
                            getRangeIndicesCached(elementArrayBuffer, indices, count, indexType, basevertex, range);
                            hasRange = 1;
                        }
                        minV = packFromMin ? range[0] : 0;
                        vtxCount = packFromMin ? ((int)(range[1] - range[0]) + 1) : ((int)range[1] + 1);
                        if (vtxCount < 1) vtxCount = 1;
                    }
                    ArrayBuffer_putInt(&outputBuffer, vtxCount * stride);
                    ArrayBuffer_putBytes(&outputBuffer,
                        (const char*)clientState->vao->attribs[i].pointer + (size_t)minV * stride,
                        vtxCount * stride);
                }
                else if (clientState->vao->attribs[i].state == VERTEX_ATTRIB_LEGACY_ENABLED) {
                    char* gathered = malloc((size_t)count * stride);
                    if (gathered) {
                        for (j = 0; j < count; j++) {
                            switch (indexType) {
                                case GL_UNSIGNED_BYTE:
                                    index = ((GLubyte*)indices)[j] + basevertex;
                                    break;
                                case GL_UNSIGNED_SHORT:
                                    index = ((GLushort*)indices)[j] + basevertex;
                                    break;
                                case GL_UNSIGNED_INT:
                                    index = ((GLuint*)indices)[j] + basevertex;
                                    break;
                                default:
                                    index = 0;
                                    break;
                            }
                            memcpy(gathered + (size_t)j * stride,
                                   (const char*)clientState->vao->attribs[i].pointer + (size_t)index * stride,
                                   stride);
                        }
                        ArrayBuffer_putBytes(&outputBuffer, gathered, count * stride);
                        free(gathered);
                    } else {
                        for (j = 0; j < count; j++) {
                            switch (indexType) {
                                case GL_UNSIGNED_BYTE:
                                    index = ((GLubyte*)indices)[j] + basevertex;
                                    break;
                                case GL_UNSIGNED_SHORT:
                                    index = ((GLushort*)indices)[j] + basevertex;
                                    break;
                                case GL_UNSIGNED_INT:
                                    index = ((GLuint*)indices)[j] + basevertex;
                                    break;
                                default:
                                    index = 0;
                                    break;
                            }
                            ArrayBuffer_putBytes(&outputBuffer,
                                (const char*)clientState->vao->attribs[i].pointer + (size_t)index * stride,
                                stride);
                        }
                    }
                }
            }
        }
    }
    else {
        for (int i = 0; i < clientState->vao->maxEnabledAttribs; i++) {
            if (clientState->vao->attribs[i].state && clientState->vao->attribs[i].pointer) {
                bool legacyEnabledWithProgram = clientState->vao->attribs[i].state == VERTEX_ATTRIB_LEGACY_ENABLED && clientState->program > 0;
                short stride = clientState->vao->attribs[i].stride;
                if (clientState->vao->attribs[i].state == VERTEX_ATTRIB_ENABLED || legacyEnabledWithProgram) {
                    ArrayBuffer_putInt(&outputBuffer, count * stride);
                    ArrayBuffer_putBytes(&outputBuffer,
                        (const char*)clientState->vao->attribs[i].pointer + (size_t)first * stride,
                        count * stride);
                }
                else if (clientState->vao->attribs[i].state == VERTEX_ATTRIB_LEGACY_ENABLED) {
                    ArrayBuffer_putBytes(&outputBuffer,
                        (const char*)clientState->vao->attribs[i].pointer + (size_t)first * stride,
                        count * stride);
                }
            }
        }
    }
}

bool setupRingBuffers(GLContext* context) {
    if (context->serverRing && context->clientRing) return true;

    int shmFds[2] = {-1, -1};
    int numFds;
    recv_fds(serverFd, shmFds, &numFds, NULL, 0);
    if (numFds != 2) goto error;
    
    context->serverRing = RingBuffer_create(shmFds[0], SERVER_RING_BUFFER_SIZE);
    if (!context->serverRing) goto error;
    
    context->clientRing = RingBuffer_create(shmFds[1], CLIENT_RING_BUFFER_SIZE);
    if (!context->clientRing) goto error;
    
    CLOSEFD(shmFds[0]);
    CLOSEFD(shmFds[1]);
    return true;
    
error:
    if (context->serverRing) {
        RingBuffer_free(context->serverRing);
        context->serverRing = NULL;
    }
    if (context->clientRing) {
        RingBuffer_free(context->clientRing);
        context->clientRing = NULL;
    }
    CLOSEFD(shmFds[0]);
    CLOSEFD(shmFds[1]);    
    return false;
}

static int gladioServerConnect() {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;

    struct sockaddr_un server_addr;
    memset(&server_addr, 0, sizeof(server_addr));
    server_addr.sun_family = AF_LOCAL;

    strncpy(server_addr.sun_path, X11_SERVER_PATH, sizeof(server_addr.sun_path) - 1);

    int res;
    do {
        res = 0;
        if (connect(fd, (struct sockaddr*)&server_addr, sizeof(struct sockaddr_un)) < 0) res = -errno;
    } 
    while (res == -EINTR);    

    if (res < 0) {
        close(fd);
        return -1;
    }

    return fd;
}

static bool sendX11AuthRequest() {
    char requestData[12] = {0};
    *(short*)(requestData + 2) = 11;
    
    int result;
    result = sock_write(serverFd, requestData, 12);
    if (result != 12) return false;
    
    char replyData[8] = {0};
    result = sock_read(serverFd, replyData, 8);
    if (result != 8) return false;
    
    int additionalDataLength = *(short*)(replyData + 6) * 4;
    char additionalData[additionalDataLength];
    result = sock_read(serverFd, additionalData, additionalDataLength);
    if (result != additionalDataLength) return false;
    
    return true;
}

bool gladioInitOnce() {
    if (serverFd == -1) {
        serverFd = gladioServerConnect();
        
        if (!sendX11AuthRequest()) {
            CLOSEFD(serverFd);
            return false;
        }
    }
    return serverFd > 0;    
}
