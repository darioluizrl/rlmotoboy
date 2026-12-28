package br.com.soltoupegou;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Random;

/**
 * Chamadas aos RPCs do Supabase feitas pelos serviços em segundo plano (DispService e RastreioService).
 *
 * - Reaproveita a conexão: o HttpURLConnection do Android guarda a conexão TLS aberta num "pool" e usa de novo
 *   no próximo pedido ao mesmo servidor, DESDE QUE a resposta seja lida até o fim e o fluxo fechado, e que
 *   disconnect() NÃO seja chamado (disconnect fecha a conexão e obriga um novo aperto de mão TLS a cada pedido).
 * - Se a conexão guardada tiver caído (o servidor fecha conexões paradas), tenta UMA vez de novo na hora,
 *   numa conexão nova, antes de contar como erro.
 * - espera(): intervalo crescente em erro (dobra a cada falha, com teto) e um pouco aleatório (jitter), para
 *   milhares de celulares não voltarem todos no mesmo segundo depois de uma queda.
 */
final class Rede {
    private Rede() {}

    /** Resposta de um pedido: código HTTP (0 = sem resposta / sem rede), texto e o Retry-After em ms (0 se não veio). */
    static final class Resposta {
        final int codigo; final String texto; final long retryAfterMs;
        Resposta(int codigo, String texto, long retryAfterMs) { this.codigo = codigo; this.texto = texto; this.retryAfterMs = retryAfterMs; }
        boolean ok() { return codigo >= 200 && codigo < 300; }
        /** O servidor respondeu algo (mesmo erro 4xx): a rede está funcionando. 5xx/429/sem resposta = servidor ocupado ou sem rede. */
        boolean falhaDeRedeOuServidor() { return codigo == 0 || codigo == 429 || codigo >= 500; }
    }

    private static final Random SORTE = new Random();

    static Resposta rpc(String base, String chave, String rpc, String corpo) {
        Resposta r = umaVez(base, chave, rpc, corpo);
        if (r.codigo == 0) r = umaVez(base, chave, rpc, corpo);   // conexão guardada caída: tenta numa nova
        return r;
    }

    private static Resposta umaVez(String base, String chave, String rpc, String corpo) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(base + "/rest/v1/rpc/" + rpc).openConnection();
            c.setRequestMethod("POST");
            c.setConnectTimeout(15_000); c.setReadTimeout(20_000);
            c.setUseCaches(false);
            c.setDoOutput(true);
            byte[] b = corpo.getBytes(StandardCharsets.UTF_8);
            c.setFixedLengthStreamingMode(b.length);
            c.setRequestProperty("Content-Type", "application/json");
            c.setRequestProperty("apikey", chave);
            if (chave.startsWith("eyJ")) c.setRequestProperty("Authorization", "Bearer " + chave);
            try (OutputStream o = c.getOutputStream()) { o.write(b); }
            int code = c.getResponseCode();
            long ra = 0;
            String h = c.getHeaderField("Retry-After");
            if (h != null) { try { ra = Math.min(600_000L, Long.parseLong(h.trim()) * 1000L); } catch (NumberFormatException ignored) {} }
            InputStream in = code >= 200 && code < 300 ? c.getInputStream() : c.getErrorStream();
            String txt = lerTudo(in);   // ler até o fim e fechar = a conexão volta para o pool
            return new Resposta(code, txt, ra);
        } catch (IOException e) {
            // erro de rede: aqui sim a conexão não serve mais
            if (c != null) { try { c.disconnect(); } catch (Exception ignored) {} }
            return new Resposta(0, null, 0);
        } catch (Exception e) {
            if (c != null) { try { c.disconnect(); } catch (Exception ignored) {} }
            return new Resposta(0, null, 0);
        }
        // sem finally { disconnect() }: é isso que deixa a conexão ser reaproveitada
    }

    private static String lerTudo(InputStream in) throws IOException {
        if (in == null) return "";
        try (InputStream x = in) {
            byte[] buf = new byte[8192]; int n;
            java.io.ByteArrayOutputStream bo = new java.io.ByteArrayOutputStream();
            while ((n = x.read(buf)) > 0) bo.write(buf, 0, n);
            return new String(bo.toByteArray(), StandardCharsets.UTF_8);   // junta os bytes antes: não quebra acento no meio
        }
    }

    /**
     * Quanto esperar até o próximo ciclo.
     * falhas = 0: o intervalo normal, com até ±jitterNormal (fração) de variação.
     * falhas = n: base × 2^n, no máximo "teto", com ±20% aleatório; nunca menos que o Retry-After do servidor.
     */
    static long espera(long base, int falhas, long teto, double jitterNormal, long retryAfterMs) {
        double v;
        if (falhas <= 0) {
            v = base * (1 + jitterNormal * (SORTE.nextDouble() * 2 - 1));
        } else {
            double alvo = Math.min((double) teto, base * Math.pow(2, Math.min(falhas, 10)));
            v = alvo * (0.8 + SORTE.nextDouble() * 0.4);
            v = Math.min(v, teto * 1.2);
        }
        return Math.max((long) v, retryAfterMs);
    }

    /** Atraso curto e aleatório (1–5 s) para quando a internet volta: espalha os celulares. */
    static long atrasoVolta() { return 1_000 + SORTE.nextInt(4_000); }
}
