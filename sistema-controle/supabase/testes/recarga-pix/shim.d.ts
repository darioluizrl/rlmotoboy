declare module "npm:@supabase/supabase-js@2" { export function createClient(url: string, key: string, o?: any): any; }
declare const Deno: { env: { get(k: string): string | undefined }; serve(h: (req: Request) => Response | Promise<Response>): void };
