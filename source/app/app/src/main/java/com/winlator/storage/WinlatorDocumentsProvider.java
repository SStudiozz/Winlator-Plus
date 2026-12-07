package com.winlator.storage;

import android.database.Cursor;
import android.database.MatrixCursor;
import android.os.CancellationSignal;
import android.os.Environment;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract;
import android.provider.DocumentsProvider;
import android.webkit.MimeTypeMap;

import androidx.annotation.Nullable;

import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.util.Base64;

/**
 * Exposes only Winlator-owned storage through Android's Storage Access Framework.
 * Files/DocumentsUI never receives the underlying filesystem path; it receives
 * narrow content:// URI grants backed by this provider.
 */
public class WinlatorDocumentsProvider extends DocumentsProvider {
    private static final String ROOT_ID = "winlator";
    private static final String ROOT_DOCUMENT_ID = "root";
    private static final String PRIVATE_DOCUMENT_ID = "private";
    private static final String DOWNLOADS_DOCUMENT_ID = "downloads";
    private static final String FILE_PREFIX = "file:";

    private static final String[] DEFAULT_ROOT_PROJECTION = new String[] {
        DocumentsContract.Root.COLUMN_ROOT_ID,
        DocumentsContract.Root.COLUMN_MIME_TYPES,
        DocumentsContract.Root.COLUMN_FLAGS,
        DocumentsContract.Root.COLUMN_ICON,
        DocumentsContract.Root.COLUMN_TITLE,
        DocumentsContract.Root.COLUMN_SUMMARY,
        DocumentsContract.Root.COLUMN_DOCUMENT_ID,
        DocumentsContract.Root.COLUMN_AVAILABLE_BYTES
    };

    private static final String[] DEFAULT_DOCUMENT_PROJECTION = new String[] {
        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
        DocumentsContract.Document.COLUMN_DISPLAY_NAME,
        DocumentsContract.Document.COLUMN_MIME_TYPE,
        DocumentsContract.Document.COLUMN_FLAGS,
        DocumentsContract.Document.COLUMN_SIZE,
        DocumentsContract.Document.COLUMN_LAST_MODIFIED,
        DocumentsContract.Document.COLUMN_ICON
    };

    private File appData;
    private File downloads;

    @Override
    public boolean onCreate() {
        File dataDir = getContext().getApplicationInfo().dataDir != null
            ? new File(getContext().getApplicationInfo().dataDir) : null;
        // Expose the complete Winlator-owned app tree: files/rootfs, Wine
        // prefixes, runtimes, logs, and the legacy storage folder.
        appData = dataDir;
        downloads = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS);
        return appData != null && appData.isDirectory();
    }

    @Override
    public Cursor queryRoots(String[] projection) {
        MatrixCursor result = new MatrixCursor(projection != null ? projection : DEFAULT_ROOT_PROJECTION);
        MatrixCursor.RowBuilder row = result.newRow();
        add(row, DocumentsContract.Root.COLUMN_ROOT_ID, ROOT_ID);
        add(row, DocumentsContract.Root.COLUMN_MIME_TYPES, "*/*");
        add(row, DocumentsContract.Root.COLUMN_FLAGS, 0);
        add(row, DocumentsContract.Root.COLUMN_ICON, com.winlator.R.mipmap.ic_launcher);
        add(row, DocumentsContract.Root.COLUMN_TITLE, "Winlator");
        add(row, DocumentsContract.Root.COLUMN_SUMMARY, "Game files and container storage");
        add(row, DocumentsContract.Root.COLUMN_DOCUMENT_ID, ROOT_DOCUMENT_ID);
        add(row, DocumentsContract.Root.COLUMN_AVAILABLE_BYTES,
            appData != null ? appData.getFreeSpace() : 0L);
        return result;
    }

    @Override
    public Cursor queryDocument(String documentId, String[] projection) throws FileNotFoundException {
        MatrixCursor result = new MatrixCursor(projection != null ? projection : DEFAULT_DOCUMENT_PROJECTION);
        addDocument(result, documentId);
        return result;
    }

    @Override
    public Cursor queryChildDocuments(String parentDocumentId, String[] projection, String sortOrder)
        throws FileNotFoundException {
        MatrixCursor result = new MatrixCursor(projection != null ? projection : DEFAULT_DOCUMENT_PROJECTION);
        if (ROOT_DOCUMENT_ID.equals(parentDocumentId)) {
            addVirtualDirectory(result, PRIVATE_DOCUMENT_ID, "All Winlator files", appData);
            if (downloads != null && downloads.isDirectory()) {
                addVirtualDirectory(result, DOWNLOADS_DOCUMENT_ID, "Shared Downloads", downloads);
            }
            return result;
        }
        File parent = fileForId(parentDocumentId);
        if (!parent.isDirectory()) throw new FileNotFoundException(parent.getPath());
        File[] children = parent.listFiles();
        if (children == null) return result;
        for (File child : children) addFile(result, child);
        return result;
    }

    @Override
    public ParcelFileDescriptor openDocument(String documentId, String mode,
                                             @Nullable CancellationSignal signal)
        throws FileNotFoundException {
        File file = fileForId(documentId);
        int access = ParcelFileDescriptor.MODE_READ_ONLY;
        if (mode.contains("w")) access = ParcelFileDescriptor.MODE_READ_WRITE
            | ParcelFileDescriptor.MODE_CREATE;
        return ParcelFileDescriptor.open(file, access);
    }

    @Override
    public String createDocument(String parentDocumentId, String mimeType, String displayName)
        throws FileNotFoundException {
        File parent = fileForId(parentDocumentId);
        if (!parent.isDirectory()) throw new FileNotFoundException(parent.getPath());
        File child = new File(parent, safeName(displayName));
        try {
            boolean created = DocumentsContract.Document.MIME_TYPE_DIR.equals(mimeType)
                ? child.mkdirs() : child.createNewFile();
            if (!created) throw new FileNotFoundException("Cannot create " + child);
            return idForFile(child);
        } catch (IOException e) {
            throw new FileNotFoundException(e.getMessage());
        }
    }

    @Override
    public void deleteDocument(String documentId) throws FileNotFoundException {
        File file = fileForId(documentId);
        if (ROOT_DOCUMENT_ID.equals(documentId) || !file.delete()) {
            if (file.isDirectory()) {
                File[] children = file.listFiles();
                if (children != null) for (File child : children) deleteRecursively(child);
                if (!file.delete()) throw new FileNotFoundException("Cannot delete " + file);
            } else if (file.exists()) {
                throw new FileNotFoundException("Cannot delete " + file);
            }
        }
    }

    @Override
    public String renameDocument(String documentId, String displayName) throws FileNotFoundException {
        File source = fileForId(documentId);
        File target = new File(source.getParentFile(), safeName(displayName));
        if (!source.renameTo(target)) throw new FileNotFoundException("Cannot rename " + source);
        return idForFile(target);
    }

    @Override
    public boolean isChildDocument(String parentDocumentId, String documentId) {
        if (ROOT_DOCUMENT_ID.equals(parentDocumentId)) {
            return PRIVATE_DOCUMENT_ID.equals(documentId) || DOWNLOADS_DOCUMENT_ID.equals(documentId);
        }
        try {
            File parent = fileForId(parentDocumentId).getCanonicalFile();
            File child = fileForId(documentId).getCanonicalFile();
            String prefix = parent.getPath() + File.separator;
            return child.getPath().startsWith(prefix);
        } catch (IOException e) {
            return false;
        }
    }

    private void addVirtualDirectory(MatrixCursor result, String id, String name, File backing) {
        if (backing != null && backing.isDirectory()) addDocumentRow(result, id, name,
            DocumentsContract.Document.MIME_TYPE_DIR,
            DocumentsContract.Document.FLAG_DIR_SUPPORTS_CREATE
                | DocumentsContract.Document.FLAG_SUPPORTS_DELETE
                | DocumentsContract.Document.FLAG_SUPPORTS_RENAME,
            0L, backing.lastModified());
    }

    private void addDocument(MatrixCursor result, String id) throws FileNotFoundException {
        if (ROOT_DOCUMENT_ID.equals(id)) {
            addDocumentRow(result, ROOT_DOCUMENT_ID, "Winlator", DocumentsContract.Document.MIME_TYPE_DIR,
                DocumentsContract.Document.FLAG_DIR_SUPPORTS_CREATE, 0L, 0L);
            return;
        }
        if (PRIVATE_DOCUMENT_ID.equals(id)) {
            addVirtualDirectory(result, PRIVATE_DOCUMENT_ID, "All Winlator files", appData);
            return;
        }
        if (DOWNLOADS_DOCUMENT_ID.equals(id)) {
            addVirtualDirectory(result, DOWNLOADS_DOCUMENT_ID, "Shared Downloads", downloads);
            return;
        }
        File file = fileForId(id);
        if (!file.exists()) throw new FileNotFoundException(file.getPath());
        addFile(result, file);
    }

    private void addFile(MatrixCursor result, File file) throws FileNotFoundException {
        String mime = file.isDirectory() ? DocumentsContract.Document.MIME_TYPE_DIR : mimeType(file);
        int flags = DocumentsContract.Document.FLAG_SUPPORTS_DELETE
            | DocumentsContract.Document.FLAG_SUPPORTS_RENAME;
        if (file.isDirectory()) flags |= DocumentsContract.Document.FLAG_DIR_SUPPORTS_CREATE;
        else flags |= DocumentsContract.Document.FLAG_SUPPORTS_WRITE;
        addDocumentRow(result, idForFile(file), file.getName(), mime, flags,
            file.isFile() ? file.length() : 0L, file.lastModified());
    }

    private void addDocumentRow(MatrixCursor result, String id, String name, String mime,
                                int flags, long size, long modified) {
        MatrixCursor.RowBuilder row = result.newRow();
        add(row, DocumentsContract.Document.COLUMN_DOCUMENT_ID, id);
        add(row, DocumentsContract.Document.COLUMN_DISPLAY_NAME, name);
        add(row, DocumentsContract.Document.COLUMN_MIME_TYPE, mime);
        add(row, DocumentsContract.Document.COLUMN_FLAGS, flags);
        add(row, DocumentsContract.Document.COLUMN_SIZE, size);
        add(row, DocumentsContract.Document.COLUMN_LAST_MODIFIED, modified);
    }

    private static void add(MatrixCursor.RowBuilder row, String column, Object value) {
        row.add(column, value);
    }

    private File fileForId(String id) throws FileNotFoundException {
        if (PRIVATE_DOCUMENT_ID.equals(id)) return checkedRoot(appData);
        if (DOWNLOADS_DOCUMENT_ID.equals(id)) return checkedRoot(downloads);
        if (!id.startsWith(FILE_PREFIX)) throw new FileNotFoundException("Unknown document " + id);
        try {
            File file = new File(new String(Base64.getUrlDecoder().decode(id.substring(FILE_PREFIX.length())), "UTF-8"));
            return checkedFile(file);
        } catch (Exception e) {
            throw new FileNotFoundException("Invalid document " + id);
        }
    }

    private File checkedRoot(File root) throws FileNotFoundException {
        if (root == null || !root.isDirectory()) throw new FileNotFoundException("Root unavailable");
        return root;
    }

    private File checkedFile(File file) throws IOException {
        File canonical = file.getCanonicalFile();
        if (inside(canonical, appData) || inside(canonical, downloads)) return canonical;
        throw new IOException("Outside exposed roots");
    }

    private static boolean inside(File file, File root) throws IOException {
        if (root == null) return false;
        String child = file.getPath();
        String parent = root.getCanonicalFile().getPath();
        return child.equals(parent) || child.startsWith(parent + File.separator);
    }

    private static String idForFile(File file) throws FileNotFoundException {
        try {
            return FILE_PREFIX + Base64.getUrlEncoder().withoutPadding()
                .encodeToString(file.getCanonicalPath().getBytes("UTF-8"));
        } catch (IOException e) {
            throw new FileNotFoundException(e.getMessage());
        }
    }

    private static String safeName(String name) {
        if (name == null || name.isEmpty() || ".".equals(name) || "..".equals(name)) return "New file";
        return name.replace('/', '_').replace('\\', '_');
    }

    private static void deleteRecursively(File file) {
        if (file.isDirectory()) {
            File[] children = file.listFiles();
            if (children != null) for (File child : children) deleteRecursively(child);
        }
        file.delete();
    }

    private static String mimeType(File file) {
        String extension = MimeTypeMap.getFileExtensionFromUrl(file.getName());
        String mime = extension.isEmpty() ? null : MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension);
        return mime == null ? "application/octet-stream" : mime;
    }
}
