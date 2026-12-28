package br.com.soltoupegou;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;


/**
 * Rastreio ao vivo de uma corrida em andamento, em segundo plano.
 * Enquanto o motoboy estiver com um serviço em execução e o rastreio ligado, este serviço
 * (com aviso fixo na barra) continua mandando a posição para o cliente acompanhar, mesmo
 * com o app minimizado ou a tela do celular apagada — o que a página sozinha (WebView) não
 * consegue fazer, porque o Android pausa a aba quando ela sai de primeiro plano.
 * Usa só o "token do link de rastreio" dessa corrida (token_moto), não guarda login.
 * O servidor recusa posição depois que o serviço é finalizado, e aí o serviço para sozinho.
 */
public class RastreioService extends Service implements LocationListener {

    static final String PREFS = "sp_rast";
    static final String CANAL = "sp_rastreio1";
    static final int ID_FIXO = 2;
    /* manda a posição a cada 9 s. O banco (rastreio_posicao) só grava se a última posição tem mais de 8 s:
       com 5 s, metade das chamadas era descartada e a posição saía a cada 10 s; com 9 s ela sai a cada 9 s
       e o app faz 44% menos chamadas (menos bateria, internet e carga no banco). */
    static final long INTERVALO_MS = 9_000;
    static final long TETO_ERRO_MS = 60_000;      // em erro/sem rede: 18 → 36 → 60 s (±20%); volta a 9 s no primeiro sucesso

    private LocationManager lm;
    private HandlerThread fio;
    private Handler h;
    private Location ultima;
    private String url, chave, moto;
    private PowerManager.WakeLock wl;
    private int falhas = 0;
    private long retryAfter = 0;
    private android.net.ConnectivityManager.NetworkCallback redeVoltou;

    /** Liga (ou troca o token) a partir da página do app. */
    static void ligar(Context c, String url, String chave, String moto) {
        c.getSharedPreferences(PREFS, MODE_PRIVATE).edit()
            .putString("url", url).putString("chave", chave).putString("moto", moto).apply();
        Intent i = new Intent(c, RastreioService.class);
        if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i); else c.startService(i);
    }

    static void desligar(Context c) {
        c.getSharedPreferences(PREFS, MODE_PRIVATE).edit().clear().apply();
        c.stopService(new Intent(c, RastreioService.class));
    }

    static boolean ligado(Context c) {
        return c.getSharedPreferences(PREFS, MODE_PRIVATE).getString("moto", null) != null;
    }

    @Override public IBinder onBind(Intent i) { return null; }

    @Override
    public void onCreate() {
        super.onCreate();
        criarCanal();
        fio = new HandlerThread("sp-rast");
        fio.start();
        h = new Handler(fio.getLooper());
        ouvirRede();
    }

    /** Internet voltou depois de falhas: manda a posição em 1–5 s em vez de esperar a espera longa. */
    private void ouvirRede() {
        if (Build.VERSION.SDK_INT < 24) return;
        try {
            android.net.ConnectivityManager cm = (android.net.ConnectivityManager) getSystemService(CONNECTIVITY_SERVICE);
            if (cm == null) return;
            redeVoltou = new android.net.ConnectivityManager.NetworkCallback() {
                @Override public void onAvailable(android.net.Network n) {
                    h.post(() -> { if (falhas > 0 && moto != null) { h.removeCallbacksAndMessages(null); h.postDelayed(RastreioService.this::ciclo, Rede.atrasoVolta()); } });
                }
            };
            cm.registerDefaultNetworkCallback(redeVoltou);
        } catch (Exception ignored) { redeVoltou = null; }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        SharedPreferences p = getSharedPreferences(PREFS, MODE_PRIVATE);
        url = p.getString("url", null); chave = p.getString("chave", null); moto = p.getString("moto", null);
        Notification fixa = aviso();
        if (Build.VERSION.SDK_INT >= 29) startForeground(ID_FIXO, fixa, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);
        else startForeground(ID_FIXO, fixa);
        if (url == null || chave == null || moto == null) { pararTudo(); return START_NOT_STICKY; }
        try {
            PowerManager pm = (PowerManager) getSystemService(POWER_SERVICE);
            if (pm != null && (wl == null || !wl.isHeld())) { wl = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "soltoupegou:rast"); wl.setReferenceCounted(false); wl.acquire(); }
        } catch (Exception ignored) {}
        ligarGps();
        h.removeCallbacksAndMessages(null);
        h.post(this::ciclo);
        return START_STICKY;   // se o Android fechar, ele volta sozinho com o mesmo token
    }

    private void ligarGps() {
        try { if (lm != null) lm.removeUpdates(this); } catch (Exception ignored) {}
        lm = (LocationManager) getSystemService(LOCATION_SERVICE);
        if (lm == null) return;
        boolean fina = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED;
        boolean grossa = checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
        if (!fina && !grossa) return;
        Looper lp = fio.getLooper();
        try {
            if (fina && lm.isProviderEnabled(LocationManager.GPS_PROVIDER))
                lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 4_000, 0, this, lp);
        } catch (Exception ignored) {}
        try {
            if (lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER))
                lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 5_000, 0, this, lp);
        } catch (Exception ignored) {}
        try {
            Location a = fina ? lm.getLastKnownLocation(LocationManager.GPS_PROVIDER) : null;
            Location b = lm.getLastKnownLocation(LocationManager.NETWORK_PROVIDER);
            ultima = a != null ? a : b;
        } catch (Exception ignored) {}
    }

    @Override public void onLocationChanged(Location l) { if (l != null) ultima = l; }
    @Override public void onStatusChanged(String s, int i, Bundle b) {}
    @Override public void onProviderEnabled(String s) {}
    @Override public void onProviderDisabled(String s) {}

    private void ciclo() {
        boolean erro = false;
        retryAfter = 0;
        try {
            if (ultima != null) {
                Rede.Resposta r = mandarPosicao(ultima.getLatitude(), ultima.getLongitude(), ultima.getAccuracy());
                String t = r.texto;
                if (t != null && (t.contains("finalizado") || t.contains("expirado") || t.contains("Link inv"))) { pararTudo(); return; }
                if (r.falhaDeRedeOuServidor()) erro = true;
                retryAfter = r.retryAfterMs;
            }
        } catch (Exception ignored) { erro = true; }
        falhas = erro ? Math.min(falhas + 1, 10) : 0;
        h.removeCallbacksAndMessages(null);
        // sem variação no ritmo normal: o banco só grava posição com mais de 8 s da anterior
        h.postDelayed(this::ciclo, Rede.espera(INTERVALO_MS, falhas, TETO_ERRO_MS, 0, retryAfter));
    }

    /** Chama o rastreio_posicao (mesmo RPC que a página já usa). A resposta traz "ok"/"finalizado"/... no texto. */
    private Rede.Resposta mandarPosicao(double lat, double lon, float prec) throws Exception {
        org.json.JSONObject b = new org.json.JSONObject();
        b.put("p_moto", moto); b.put("p_lat", lat); b.put("p_lon", lon); b.put("p_prec", prec);
        return Rede.rpc(url, chave, "rastreio_posicao", b.toString());
    }

    private PendingIntent abrirApp() {
        Intent i = new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        return PendingIntent.getActivity(this, 0, i, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private Notification aviso() {
        Notification.Builder b = Build.VERSION.SDK_INT >= 26 ? new Notification.Builder(this, CANAL) : new Notification.Builder(this);
        return b.setSmallIcon(android.R.drawable.ic_menu_mylocation).setContentTitle("Rastreio da corrida ativo")
                .setContentText("O cliente está acompanhando sua posição. Toque para abrir.")
                .setOngoing(true).setOnlyAlertOnce(true).setPriority(Notification.PRIORITY_LOW).setShowWhen(false)
                .setContentIntent(abrirApp()).build();
    }

    private void criarCanal() {
        if (Build.VERSION.SDK_INT < 26) return;
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (nm == null) return;
        NotificationChannel ch = new NotificationChannel(CANAL, "Rastreio da corrida", NotificationManager.IMPORTANCE_LOW);
        ch.setSound(null, null); ch.enableVibration(false); ch.setShowBadge(false);
        ch.setDescription("Aviso fixo enquanto o rastreio ao vivo de uma corrida está ligado");
        nm.createNotificationChannel(ch);
    }

    private void pararTudo() {
        getSharedPreferences(PREFS, MODE_PRIVATE).edit().clear().apply();
        try { if (lm != null) lm.removeUpdates(this); } catch (Exception ignored) {}
        if (h != null) h.removeCallbacksAndMessages(null);
        if (Build.VERSION.SDK_INT >= 24) stopForeground(STOP_FOREGROUND_REMOVE); else stopForeground(true);
        stopSelf();
    }

    @Override
    public void onDestroy() {
        try {
            if (redeVoltou != null && Build.VERSION.SDK_INT >= 24) {
                android.net.ConnectivityManager cm = (android.net.ConnectivityManager) getSystemService(CONNECTIVITY_SERVICE);
                if (cm != null) cm.unregisterNetworkCallback(redeVoltou);
            }
        } catch (Exception ignored) {}
        try { if (lm != null) lm.removeUpdates(this); } catch (Exception ignored) {}
        if (h != null) h.removeCallbacksAndMessages(null);
        try { if (wl != null && wl.isHeld()) wl.release(); } catch (Exception ignored) {}
        if (fio != null) fio.quitSafely();
        super.onDestroy();
    }
}
