package br.com.rlentregas;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;

import java.io.File;
import java.io.FileNotFoundException;

/** Entrega a outro app (WhatsApp, e-mail...) o arquivo que a página pediu para compartilhar (ex.: o recibo).
 *  Só leitura, só da pasta de cache "compartilhar" do app, e só para quem recebeu a permissão no Intent. */
public class ArquivoProvider extends ContentProvider {
    public static final String AUTH = "rlentregas.com.br.arquivos";

    public static File dir(android.content.Context c) {
        File d = new File(c.getCacheDir(), "compartilhar");
        if (!d.exists()) d.mkdirs();
        return d;
    }

    static String tipo(String nome) {
        String n = nome == null ? "" : nome.toLowerCase();
        if (n.endsWith(".pdf")) return "application/pdf";
        if (n.endsWith(".png")) return "image/png";
        if (n.endsWith(".jpg") || n.endsWith(".jpeg")) return "image/jpeg";
        return "application/octet-stream";
    }

    private File arquivo(Uri uri) throws FileNotFoundException {
        String nome = uri.getLastPathSegment();
        if (nome == null || nome.isEmpty() || nome.contains("/") || nome.contains("..")) throw new FileNotFoundException();
        File f = new File(dir(getContext()), nome);
        if (!f.exists()) throw new FileNotFoundException();
        return f;
    }

    @Override public boolean onCreate() { return true; }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String modo) throws FileNotFoundException {
        if (modo != null && !"r".equals(modo)) throw new FileNotFoundException();
        return ParcelFileDescriptor.open(arquivo(uri), ParcelFileDescriptor.MODE_READ_ONLY);
    }

    /** Nome e tamanho: o WhatsApp e outros apps pedem isso para mostrar o anexo. */
    @Override
    public Cursor query(Uri uri, String[] colunas, String s, String[] a, String o) {
        File f;
        try { f = arquivo(uri); } catch (FileNotFoundException e) { return null; }
        if (colunas == null) colunas = new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
        java.util.ArrayList<String> cs = new java.util.ArrayList<>();
        java.util.ArrayList<Object> vs = new java.util.ArrayList<>();
        for (String c : colunas) {
            if (OpenableColumns.DISPLAY_NAME.equals(c)) { cs.add(c); vs.add(f.getName()); }
            else if (OpenableColumns.SIZE.equals(c)) { cs.add(c); vs.add(f.length()); }
        }
        MatrixCursor m = new MatrixCursor(cs.toArray(new String[0]), 1);
        m.addRow(vs.toArray());
        return m;
    }

    @Override public String getType(Uri u) { return tipo(u.getLastPathSegment()); }
    @Override public Uri insert(Uri u, ContentValues v) { return null; }
    @Override public int delete(Uri u, String s, String[] a) { return 0; }
    @Override public int update(Uri u, ContentValues v, String s, String[] a) { return 0; }
}
