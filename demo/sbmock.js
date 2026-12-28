/* Soltou, Pegou · modo DEMONSTRAÇÃO: banco simulado no navegador (nada vai para o banco real) */
/* Supabase simulado para teste de interface (estado salvo no localStorage do navegador de teste) */
(function(){
  const K="__demodb"; const DU=window.DEMO_U||null;
  const load=()=>{ const db=JSON.parse(localStorage.getItem(K)||"null")||{session:null,users:[],membros:[],perfis:[],documentos:[],convites:[],docs:[],storage:{}};
    if(DU){ const u=db.users.find(x=>x.id===DU); db.session=u?{user:u}:null; } return db; };
  const save=db=>localStorage.setItem(K,JSON.stringify(db));
  const err=m=>({data:null,error:{message:m}});
  const uid=()=>"u-"+Math.random().toString(36).slice(2,10);
  function me(db){ return db.session&&db.session.user; }
  function isAdmin(db){ const u=me(db); return !!u && db.membros.some(m=>m.user_id===u.id&&m.ativo&&["admin","dono"].includes(m.papel)); }
  function isDono(db){ const u=me(db); return !!u && db.membros.some(m=>m.user_id===u.id&&m.ativo&&m.papel==="dono"); }
  function rlsSelect(db,t,rows){
    const u=me(db); if(!u) return [];
    if(t==="docs") return db.membros.some(m=>m.user_id===u.id&&m.ativo&&["dono","admin","funcionario","orcamento"].includes(m.papel))?rows:[];
    if(t==="convites") return isAdmin(db)?rows:[];
    if(["perfis","documentos","membros"].includes(t)) return rows.filter(r=>r.user_id===u.id||isAdmin(db));
    if(t==="candidaturas") return rows.filter(r=>r.prestador_id===u.id||isAdmin(db)||(db.servicos||[]).some(s=>s.id===r.servico_id&&s.criado_por===u.id));
    if(t==="servicos") return rows.filter(r=>r.criado_por===u.id||r.pego_por===u.id||isAdmin(db));
    if(t==="config_sistema") return db.membros.some(m=>m.user_id===u.id&&m.ativo)?rows:[];
    return rows;
  }
  function Q(t){ this.t=t; this.f=[]; this.op="select"; this.single=false; this.ord=null; }
  Q.prototype.select=function(){ return this; };
  Q.prototype.eq=function(c,v){ this.f.push(r=>r[c]===v); return this; };
  Q.prototype.in=function(c,v){ this.f.push(r=>v.includes(r[c])); return this; };
  Q.prototype.order=function(c,o){ this.ord=[c,(o&&o.ascending===false)?-1:1]; return this; };
  Q.prototype.range=function(){ return this; };
  /* revisão 24/12: o app usa .is/.gte/.lte/.neq/.limit/.or; sem eles a demo quebrava ("is is not a function") e "Meus serviços" não carregava */
  Q.prototype.is=function(c,v){ this.f.push(r=>v===null?(r[c]===null||r[c]===undefined):r[c]===v); return this; };
  Q.prototype.neq=function(c,v){ this.f.push(r=>r[c]!==v); return this; };
  Q.prototype.gte=function(c,v){ this.f.push(r=>r[c]!=null&&r[c]>=v); return this; };
  Q.prototype.lte=function(c,v){ this.f.push(r=>r[c]!=null&&r[c]<=v); return this; };
  Q.prototype.limit=function(){ return this; };
  Q.prototype.gt=function(c,v){ this.f.push(r=>r[c]!=null&&r[c]>v); return this; };
  Q.prototype.lt=function(c,v){ this.f.push(r=>r[c]!=null&&r[c]<v); return this; };
  Q.prototype.not=function(c,op,v){ if(op==='is'&&v===null) this.f.push(r=>r[c]!=null); return this; };
  Q.prototype.or=function(){ return this; };
  Q.prototype.maybeSingle=function(){ this.single=true; return this; };
  Q.prototype.insert=function(v){ this.op="insert"; this.v=v; return this; };
  Q.prototype.update=function(v){ this.op="update"; this.v=v; return this; };
  Q.prototype.delete=function(){ this.op="delete"; return this; };
  Q.prototype.then=function(res,rej){ return Promise.resolve(this.run()).then(res,rej); };
  Q.prototype.run=function(){
    const db=load(); const tab=db[this.t]=db[this.t]||[]; const u=me(db);
    if(this.op==="select"){ let rows=rlsSelect(db,this.t,tab).filter(r=>this.f.every(f=>f(r)));
      if(this.ord){ const [c,d]=this.ord; rows.sort((a,b)=>(a[c]>b[c]?1:-1)*d); }
      return {data:this.single?(rows[0]||null):rows,error:null}; }
    if(this.op==="insert"){
      const rows=(Array.isArray(this.v)?this.v:[this.v]).map(x=>({...x}));
      if(this.t==="convites"){ if(!isAdmin(db)) return err("new row violates row-level security policy"); rows.forEach(r=>{r.usos=0;r.ativo=true;r.criado_em=new Date().toISOString();}); }
      if(this.t==="documentos"){ const p=db.perfis.find(p=>p.user_id===u.id); if(!p||!["pendente","recusado","aprovado"].includes(p.status)) return err("new row violates row-level security policy for table \"documentos\"");
        rows.forEach(r=>{ r.id=uid(); r.user_id=u.id; r.criado_em=new Date().toISOString(); if(!r.caminho.startsWith(u.id+"/")) throw new Error("rls"); }); }
      tab.push(...rows); save(db); return {data:null,error:null}; }
    const alvo=rlsSelect(db,this.t,tab).filter(r=>this.f.every(f=>f(r)));
    if(this.op==="update"){ if(this.t==="convites"&&!isAdmin(db)) return {data:null,error:null}; alvo.forEach(r=>Object.assign(r,this.v)); save(db); return {data:null,error:null}; }
    if(this.op==="delete"){ db[this.t]=tab.filter(r=>!alvo.includes(r)); save(db); return {data:null,error:null}; }
  };
  /* parâmetros do Painel do dono (cfg_parametros da migração 97): valor inicial = comportamento de hoje */
  const CFG_PARAMS=[["operacao.pausar_fretes","operacao","simples","bool",false,null,null,null,true,"Pausar novos fretes"],
    ["operacao.mensagem_pausa","operacao","simples","texto","Novos fretes estão pausados no momento. Tente de novo mais tarde.",0,200,null,true,"Mensagem da pausa"],
    ["aviso.faixa_ligada","aviso","simples","bool",false,null,null,null,true,"Faixa de aviso ligada"],["aviso.faixa_texto","aviso","simples","texto","",0,200,null,true,"Texto da faixa de aviso"],
    ["cancelamento.taxa_deslocamento","cancelamento","simples","num",15,0,200,"R$",true,"Taxa de deslocamento"],["pagamento.horas_baixa_motoboy","pagamento","simples","int",48,12,168,"h",false,"Horas para o motoboy dar baixa no pagamento"],
    ["bloqueio.dias_permitidos","bloqueio","avancado","lista_int",[1,3,7],1,90,"dias",true,"Prazos de bloqueio"],["convite.dias_validade","convite","simples","int",30,1,365,"dias",false,"Validade do convite pessoal"],
    ["frete.extra_maximo","frete","simples","num",100,0,100,"R$",true,"Máximo acima da tabela"],["frete.max_paradas","frete","avancado","int",20,1,30,"entregas",true,"Máximo de entregas por serviço"],
    ["agenda.dias_maximo","agenda","simples","int",60,1,180,"dias",true,"Agendar com até"],["viagem.km_minimo","viagem","avancado","num",90,20,500,"km",true,"Viagem longa a partir de"],
    ["viagem.valor_km","viagem","simples","num",1,0.1,20,"R$/km",true,"Viagem com encaixe: valor por km"],["viagem.prazo_hora","viagem","avancado","int",18,8,23,"h",true,"Viagem com encaixe: entregar até"],
    ["viagem.so_moto","viagem","avancado","bool",true,null,null,null,true,"Viagem com encaixe só para moto"],["cadastro.exigir_docs_para_pegar","cadastro","simples","bool",true,null,null,null,true,"Exigir documentos para pegar frete"],
    ["alertas.sem_candidato_min","alertas","avancado","int",10,2,120,"min",false,"Alerta de frete sem interessado"],["comunicados.dono_publica_direto","comunicados","simples","bool",false,null,null,null,false,"Comunicado do dono sem aprovação"],
    ["suporte.min_alta","suporte","avancado","int",5,1,120,"min",false,"Suporte: prioridade alta depois de"],["suporte.min_urgente","suporte","avancado","int",15,2,240,"min",false,"Suporte: urgente depois de"]];
  /* 100: documentos de quem pega (mesma regra de _docs_faltando_pegar) */
  function docsFaltaPegar(db,uid){ const p=db.perfis.find(x=>x.user_id===uid); if(!p||p.equipe) return []; const t=new Set((db.documentos||[]).filter(d=>d.user_id===uid).map(d=>d.tipo));
    return [["selfie","Selfie"],["cnh","CNH"],["crlv","Documento do veículo"]].concat(p.veiculo==="caminhao"?[["antt","Registro ANTT"]]:[]).filter(([k])=>!t.has(k)).map(([,n])=>n); }
  function cfgParams(db){ if(!db.cfg_parametros){ db.cfg_parametros=CFG_PARAMS.map(([chave,grupo,nivel,tipo,v,minimo,maximo,unidade,publico,rotulo])=>({chave,grupo,nivel,tipo,valor:v,padrao:v,minimo,maximo,unidade,publico,rotulo,ajuda:null,atualizado_em:null})); } return db.cfg_parametros; }
  function cfgHist(db,origem,chave,antes,depois,acao,motivo){ db.cfg_historico=db.cfg_historico||[]; const u=me(db); db.cfg_historico.push({id:db.cfg_historico.length+1,origem,chave,antes:antes===undefined?null:antes,depois,por:u?u.id:null,por_email:u?u.email:null,acao,motivo,em:new Date().toISOString()}); }
  /* tabela por veículo (migrações 95/96): mesmo padrão do servidor (_veic_padrao = SP_VEIC_PADRAO do app) e a mesma regra de gravar
     (_veic_tab): veículo que não veio fica como estava, campo ausente/null volta ao padrão, moto não tem veic_tab, nome até 40 e descrição até 120 letras */
  const VEIC_LISTA=["moto","carro","utilitario","utilitario_medio","furgao","caminhao"];
  const VEIC_PADRAO={
    carro:{nome:"Carro de passeio",espera_min:20,espera_valor:0.4,taxa_cancel:30,multa_atraso:20,retorno_pct:50,ajudante:70},
    utilitario:{nome:"Utilitário leve",descricao:"Fiorino, picapes e similares · até 550 kg",ate_km:30,valor:150,por_km:3,ponto_extra:10,espera_min:30,espera_valor:0.5,taxa_cancel:40,multa_atraso:30,retorno_pct:50,ajudante:70},
    utilitario_medio:{nome:"Utilitário médio",descricao:"HR, Bongo, van e similares · até 1.500 kg",ate_km:30,valor:220,por_km:4,ponto_extra:25,espera_min:30,espera_valor:0.5,taxa_cancel:50,multa_atraso:50,retorno_pct:50,ajudante:70},
    furgao:{nome:"Iveco, Master baú",descricao:"Específico · até 1.800/2.000 kg",ate_km:30,valor:320,por_km:5,ponto_extra:25,espera_min:30,espera_valor:0.5,taxa_cancel:50,multa_atraso:50,retorno_pct:50,ajudante:70},
    caminhao:{nome:"Caminhão",descricao:"3/4, truck, carretas · valor a combinar entre as partes",multa_atraso:50}};
  const VT_FAIXA={ate_km:[1,200],valor:[1,5000],por_km:[0,100],ponto_extra:[0,500],espera_min:[0,240],espera_valor:[0,50],taxa_cancel:[0,1000],multa_atraso:[0,1000],retorno_pct:[0,100],ajudante:[0,1000]};
  function tabSalvar(db,p){ const r0=(db.config_sistema||[]).find(x=>x.chave==="tabela_oficial"), velho=(r0&&r0.valor&&r0.valor.veic_tab)||{};
    if(!(p.faixa1_km>=1&&p.faixa2_km>p.faixa1_km&&p.faixa2_valor>=p.faixa1_valor)||!(p.fator&&p.fator.carro>=1&&p.fator.utilitario>=1&&p.fator.caminhao>=1)) throw "Valores da tabela inválidos. Confira as faixas e os multiplicadores.";
    const v={...p}; delete v.veic_tab; v.fator={carro:p.fator.carro,utilitario:p.fator.utilitario,caminhao:p.fator.caminhao};
    if(!p.veic_tab){ if(Object.keys(velho).length) v.veic_tab=velho; return v; }
    const vt={...velho};
    for(const [k,c] of Object.entries(p.veic_tab)){ if(!VEIC_PADRAO[k]) throw "Veículo sem tabela própria: "+k; const e={};
      for(const [f,[a,b]] of Object.entries(VT_FAIXA)) if(c[f]!=null){ const x=Number(c[f]); if(!isFinite(x)||x<a||x>b||(f==="espera_min"&&x!==Math.round(x))) throw `Valor inválido na tabela de ${VEIC_PADRAO[k].nome} (${f}).`; e[f]=x; }
      for(const [f,mx] of [["nome",40],["descricao",120]]) if(typeof c[f]==="string"&&c[f].trim()){ if(c[f].trim().length>mx) throw "Texto muito longo na tabela de "+k+"."; e[f]=c[f].trim(); }
      const tem=["ate_km","valor","por_km","ponto_extra"].some(f=>f in e);
      if(["carro","caminhao"].includes(k)&&tem) throw "O preço de "+k+" não é por esta tabela.";
      if(!["carro","caminhao"].includes(k)&&!["ate_km","valor","por_km","ponto_extra"].every(f=>f in e)) throw "Preencha km, valor, valor por km e parada extra de "+VEIC_PADRAO[k].nome+".";
      vt[k]=e; }
    v.veic_tab=vt; return v; }
  /* suporte (99): mesmas regras de prioridade de _sup_linhas */
  function supPode(db){ const u=me(db); return !!u && db.membros.some(m=>m.user_id===u.id&&m.ativo&&(m.papel==="dono"||(m.papel==="admin"&&m.permissoes&&m.permissoes.ver_ocorrencias))); }
  function supNome(db,id){ const p=db.perfis.find(x=>x.user_id===id); if(p) return p.marca_nome||p.nome; const m=db.membros.find(x=>x.user_id===id); return m?(m.nome||String(m.email||"").split("@")[0]):"Alguém"; }
  function supOnline(p){ return !!p.visto_em&&Date.now()-new Date(p.visto_em)<3*60e3; }
  function supLim(db){ const P=cfgParams(db), g=(k,d)=>{ const x=P.find(y=>y.chave===k); return x&&typeof x.valor==="number"?x.valor:d; }; const al=Math.max(1,g("suporte.min_alta",5)); return [al,Math.max(al+1,g("suporte.min_urgente",15))]; }
  function supLinhas(db,ids){ const [al,ur]=supLim(db), L=db.suporte||[], agora=Date.now();
    return [...new Set(ids)].map(uid=>{ const p=db.perfis.find(x=>x.user_id===uid); if(!p) return null;
      const ms=L.filter(m=>m.user_id===uid), reais=ms.filter(m=>m.tipo!=="sistema"), u=reais[reais.length-1];
      let ia=-1; reais.forEach((m,i)=>{ if(m.de_admin) ia=i; }); const esp=reais.slice(ia+1).filter(m=>!m.de_admin);
      const mk=(db.suporte_marcas||[]).find(x=>x.user_id===uid)||{};
      const espera=esp.length&&!(mk.resolvida_em&&new Date(mk.resolvida_em)>=new Date(esp[esp.length-1].criado_em))?(mk.resolvida_em?esp.filter(m=>new Date(m.criado_em)>new Date(mk.resolvida_em)):esp):[];
      const desde=espera.length?espera[0].criado_em:null, emin=desde?Math.floor((agora-new Date(desde))/60e3):null;
      const fr=(db.servicos||[]).filter(s=>(s.pego_por===uid||s.criado_por===uid)&&["aceito","em_andamento"].includes(s.status)).sort((x,y)=>(y.status==="em_andamento")-(x.status==="em_andamento"))[0];
      const nrec=(db.servicos||[]).some(s=>s.pego_por===uid&&s.status==="concluido"&&!s.recebido_em&&s.nao_recebi_em&&agora-new Date(s.nao_recebi_em)<7*864e5)||espera.some(m=>(m.tipo||"texto")==="texto"&&/n[aã]o\s+receb/i.test(m.texto));
      const pagv=!!p.envia&&(db.servicos||[]).some(s=>s.criado_por===uid&&s.status==="concluido"&&!s.recebido_em&&!s.pag_liberado_em&&s.concluido_em&&agora-new Date(s.concluido_em)>36*3600e3);
      const prio=!desde?(u?"respondida":"nenhuma"):(fr||nrec||emin>=ur)?"urgente":(emin>=al||pagv)?"alta":"normal";
      const motivo=prio==="urgente"?(fr?`Frete #${fr.numero} ${fr.status==="em_andamento"?"em andamento":"aceito"}`:nrec?"Disse que não recebeu":`Esperando há ${emin} min`)
        :prio==="alta"?(emin>=al?`Esperando há ${emin} min`:"Pagamento vencido (bloqueada)"):prio==="normal"?(emin<1?"Mensagem nova":`Esperando há ${emin} min`)
        :prio==="respondida"?(mk.resolvida_em&&u&&new Date(mk.resolvida_em)>=new Date(u.criado_em)?"Resolvida":"Respondida"):"Sem conversa ainda";
      const sel=(db.documentos||[]).filter(d=>d.user_id===uid&&d.tipo==="selfie"&&!/\.pdf$/i.test(d.caminho)).pop();
      return {user_id:uid,nome:p.marca_nome||p.nome,tipo:p.tipo,status:p.status,telefone:p.telefone,selfie:sel?sel.caminho:null,visto_em:p.visto_em||null,online:supOnline(p),
        tem_conversa:!!u,ultima:u?u.texto:null,ultima_tipo:u?(u.tipo||"texto"):null,ultima_em:u?u.criado_em:null,ultima_admin:u?!!u.de_admin:null,
        nao_lidas:ms.filter(m=>!m.de_admin&&!m.lida).length,espera_desde:desde,espera_min:emin,fixada:!!mk.fixada,resolvida_em:mk.resolvida_em||null,
        frete_id:fr?fr.id:null,frete_numero:fr?fr.numero:null,frete_status:fr?fr.status:null,nao_recebi:nrec,pag_vencido:pagv,prioridade:prio,motivo}; }).filter(Boolean); }
  const rpcs={
    primeiro_admin(db){ return null; },
    verificar_convite(db,a){ const c=db.convites.find(c=>c.codigo===String(a.p_codigo||"").trim().toUpperCase()); return c&&c.ativo&&c.usos<c.usos_max&&(!c.expira_em||new Date(c.expira_em)>new Date())?c.tipo:null; },
    registrar_cadastro(db,a){ const u=me(db); if(!u) throw "Entre com sua conta primeiro";
      const c=db.convites.find(c=>c.codigo===String(a.p_convite||"").trim().toUpperCase());
      if(!c||!c.ativo||c.usos>=c.usos_max) throw "Convite inválido, vencido ou já usado";
      if(db.perfis.some(p=>p.user_id===u.id)) throw "Você já tem um cadastro";
      const d=a.p_dados; if(db.perfis.some(p=>p.documento===d.documento)) throw "Já existe um cadastro com este CPF/CNPJ. Fale com a RL.";
      const now=new Date().toISOString();
      const env=d.envia!=null?d.envia:c.tipo==="contratante", rec=d.recebe!=null?d.recebe:c.tipo==="prestador";
      if(!env&&!rec) throw "Marque se você envia serviços, recebe serviços ou os dois";
      if(!d.pix_tipo) throw "Escolha o tipo da chave PIX"; if(!d.pix_chave) throw "Informe a chave PIX"; if(!d.pix_nome||!d.pix_nome.includes(" ")) throw "Informe o nome completo de quem recebe o PIX"; if(!d.pix_banco) throw "Informe o banco da chave PIX";
      db.perfis.push({pix_tipo:d.pix_tipo,pix_chave:d.pix_chave,pix_nome:d.pix_nome,pix_banco:d.pix_banco,user_id:u.id,email:u.email,tipo:rec?"prestador":"contratante",envia:env,recebe:rec,pessoa:d.pessoa||"pf",nome:d.nome,documento:d.documento,telefone:d.telefone,cidade:d.cidade||null,
        veiculo:rec?d.veiculo:null,placa:rec?d.placa.toUpperCase():null,modelo:rec?(d.modelo||null):null,cnh_validade:rec?d.cnh_validade:null,
        status:"pendente",motivo:null,convite:c.codigo,criado_em:now,atualizado_em:now});
      db.membros=db.membros.filter(m=>m.user_id!==u.id); db.membros.push({user_id:u.id,email:u.email,papel:rec?"prestador":"contratante",ativo:false}); c.usos++; return c.tipo; },
    atualizar_cadastro(db,a){ const u=me(db); const p=db.perfis.find(p=>p.user_id===u.id); if(!["pendente","recusado"].includes(p.status)) throw "Cadastro aprovado: para mudar dados, fale com a RL";
      Object.assign(p,a.p_dados,{status:"pendente",motivo:null,atualizado_em:new Date().toISOString()}); return null; },
    decidir_cadastro(db,a){ if(!isAdmin(db)) throw "Apenas administradores"; const p=db.perfis.find(p=>p.user_id===a.p_user);
      if(!a.p_aprovar&&!(a.p_motivo||"").trim()) throw "Informe o motivo da recusa";
      p.status=a.p_aprovar?"aprovado":"recusado"; p.motivo=a.p_aprovar?null:a.p_motivo; db.membros.find(m=>m.user_id===a.p_user).ativo=!!a.p_aprovar; return null; },
    bloquear_usuario(db,a){ db.membros.find(m=>m.user_id===a.p_user).ativo=false; const p=db.perfis.find(p=>p.user_id===a.p_user); if(p) p.status="bloqueado"; return null; },
    desbloquear_cadastro(db,a){ db.membros.find(m=>m.user_id===a.p_user).ativo=true; db.perfis.find(p=>p.user_id===a.p_user).status="aprovado"; return null; },
    cfg_usuarios(db){ if(!isDono(db)) throw "Apenas a RL (dono do sistema) pode fazer isso";
      return db.users.map(u=>{ const m=db.membros.find(x=>x.user_id===u.id)||{}; const p=db.perfis.find(x=>x.user_id===u.id)||{};
        return {user_id:u.id,email:u.email,nome:p.nome||null,papel:m.papel||null,tipo:p.tipo||null,ativo:!!m.ativo,cadastro:p.status||null,removido_em:m.removido_em||null,criado_em:"2026-11-01T00:00:00Z",ultimo_acesso:u.ult||null,envia:!!p.envia,gestao:!!p.gestao}; }); },
    cfg_gestao(db,a){ if(!isDono(db)) throw "Apenas a RL (dono do sistema) pode fazer isso"; const p=db.perfis.find(x=>x.user_id===a.p_user&&x.envia); if(!p) throw "O painel de gestão é para quem envia serviços"; p.gestao=a.p_ligar; return "ok"; },
    minha_marca(db,a){ const p=db.perfis.find(x=>x.user_id===me(db).id); if(!p) throw "Complete seu cadastro primeiro"; if(!p.envia) throw "A marca nos recibos é para quem envia serviços"; p.marca_nome=(a.p_nome||"").trim()||null; if(a.p_logo!==null&&a.p_logo!==undefined) p.marca_logo=a.p_logo||null; return "ok"; },
    gestao_servicos(db,a){ const p=db.perfis.find(x=>x.user_id===me(db).id); if(!p||!p.gestao) throw "O painel de gestão não está liberado para sua conta. Fale com o suporte do Soltou, Pegou.";
      return (db.servicos||[]).filter(s=>s.criado_por===p.user_id).map(s=>{ const q=db.perfis.find(x=>x.user_id===s.pego_por)||{}; return {...s,espera_min:s.espera_min||0,espera_valor:s.espera_valor||0,quem_pegou:q.nome||null,placa:q.placa||null}; }); },
    cfg_definir_papel(db,a){ if(!isDono(db)) throw "Apenas a RL (dono do sistema) pode fazer isso"; const u=db.users.find(x=>x.email===a.p_email.toLowerCase()); if(!u) throw "O e-mail "+a.p_email+" ainda não criou o acesso no sistema";
      if(u.id===me(db).id) throw "Você não pode mudar o seu próprio perfil"; if(db.perfis.some(p=>p.user_id===u.id)) throw "Este e-mail é de uma empresa/motoboy.";
      let m=db.membros.find(x=>x.user_id===u.id); if(!m){ m={user_id:u.id,email:u.email}; db.membros.push(m); } Object.assign(m,{papel:a.p_papel,ativo:true,removido_em:null}); return "ok"; },
    cfg_bloquear(db,a){ if(!isDono(db)) throw "Apenas a RL (dono do sistema) pode fazer isso"; if(a.p_user===me(db).id) throw "Você não pode bloquear a si mesmo";
      const m=db.membros.find(x=>x.user_id===a.p_user); if(m&&m.removido_em) throw "Este usuário foi removido. Use Restaurar."; if(m) m.ativo=!a.p_bloquear;
      const p=db.perfis.find(x=>x.user_id===a.p_user); if(p) p.status=a.p_bloquear?"bloqueado":(p.status==="bloqueado"?"aprovado":p.status); db.__log=(db.__log||[]).concat("bloq:"+a.p_user+":"+a.p_bloquear); return "ok"; },
    cfg_remover(db,a){ if(!isDono(db)) throw "Apenas a RL (dono do sistema) pode fazer isso"; if(a.p_user===me(db).id) throw "Você não pode remover a si mesmo";
      let m=db.membros.find(x=>x.user_id===a.p_user); const u=db.users.find(x=>x.id===a.p_user); const p=db.perfis.find(x=>x.user_id===a.p_user);
      if(a.p_remover){ if(!m){ m={user_id:u.id,email:u.email,papel:p?p.tipo:"funcionario"}; db.membros.push(m); } m.ativo=false; m.removido_em=new Date().toISOString(); if(p) p.status="bloqueado"; }
      else { m.ativo=true; m.removido_em=null; if(p&&p.status==="bloqueado") p.status="aprovado"; } return "ok"; },
    cfg_salvar(db,a){ if(!isDono(db)) throw "Apenas a RL (dono do sistema) pode fazer isso"; db.config_sistema=db.config_sistema||[]; let r=db.config_sistema.find(x=>x.chave===a.p_chave);
      if(a.p_chave==="tabela_oficial") a={...a,p_valor:tabSalvar(db,a.p_valor)};
      if(a.p_chave==="veiculos"){ const old=(r&&r.valor)||{}; const v={}; VEIC_LISTA.forEach(k=>v[k]=a.p_valor[k]!=null?!!a.p_valor[k]:(["moto","carro","utilitario","caminhao"].includes(k)?false:!!old[k])); if(!Object.values(v).some(Boolean)) throw "Libere pelo menos um tipo de veículo"; a={...a,p_valor:v}; }
      if(a.p_chave==="distribuicao" && a.p_valor.raio_maximo_km<a.p_valor.raio_inicial_km) throw "Valores de distribuição inválidos";
      if(a.p_chave==="mapa" && a.p_valor.token && !/^pk\./.test(a.p_valor.token)) throw "Use a chave pública do Mapbox (pk.)";
      if(!r){ r={chave:a.p_chave,valor:null}; db.config_sistema.push(r); } cfgHist(db,"config_sistema",a.p_chave,r.valor,a.p_valor,db.__acao||"salvar",null); delete db.__acao;
      r.valor=a.p_valor; r.atualizado_em=new Date().toISOString(); return "ok"; },
    /* Painel do dono (migração 97): mínimo para o demo do dono mostrar o painel. Mesmas chaves de saída do contrato. */
    cfg_painel(db){ if(!isDono(db)) throw "Apenas o dono pode fazer isso"; const P=cfgParams(db);
      return {parametros:P.map(x=>({...x})),regras:Object.fromEntries((db.config_sistema||[]).map(c=>[c.chave,{valor:c.valor,em:c.atualizado_em||null}])),historico_n:(db.cfg_historico||[]).length}; },
    dono_docs_pegar_resumo(db){ if(!isDono(db)) throw "Apenas o dono do sistema pode fazer isso"; const L=db.perfis.filter(p=>p.status==="aprovado"&&p.recebe&&!p.equipe), F=L.map(p=>docsFaltaPegar(db,p.user_id)), n=k=>F.filter(f=>f.includes(k)).length;
      return {aprovados:L.length,sem_docs:F.filter(f=>f.length).length,selfie:n("Selfie"),cnh:n("CNH"),crlv:n("Documento do veículo"),antt:n("Registro ANTT"),ligado:(cfgParams(db).find(x=>x.chave==="cadastro.exigir_docs_para_pegar")||{}).valor!==false}; },
    cfg_publico(db){ return Object.fromEntries(cfgParams(db).filter(x=>x.publico).map(x=>[x.chave,x.valor])); },
    cfg_param_salvar(db,a){ if(!isDono(db)) throw "Apenas o dono pode fazer isso"; const p=cfgParams(db).find(x=>x.chave===a.p_chave); if(!p) throw "Configuração desconhecida"; let v=a.p_valor;
      if(v===null||v===undefined) throw `Preencha o valor de "${p.rotulo}"`;
      if(p.tipo==="int"||p.tipo==="num"){ v=Number(v); if(!isFinite(v)) throw `"${p.rotulo}" precisa ser um número`; if(p.tipo==="int"&&v!==Math.round(v)) throw `"${p.rotulo}" precisa ser um número inteiro`;
        if((p.minimo!=null&&v<p.minimo)||(p.maximo!=null&&v>p.maximo)) throw `"${p.rotulo}" precisa ficar entre ${p.minimo} e ${p.maximo}`; }
      if(p.tipo==="bool"&&typeof v!=="boolean") throw `"${p.rotulo}" é sim ou não`;
      if(p.tipo==="texto"&&(typeof v!=="string"||v.length>(p.maximo||500))) throw `"${p.rotulo}": texto longo demais`;
      if(p.tipo==="lista_int"&&(!Array.isArray(v)||!v.length||v.length>5||v.some(n=>!(n>=1&&n<=90)))) throw `"${p.rotulo}": use de 1 a 5 prazos, de 1 a 90 dias`;
      cfgHist(db,"cfg_parametros",p.chave,p.valor,v,db.__acao||"salvar",a.p_motivo||null); delete db.__acao; p.valor=v; p.atualizado_em=new Date().toISOString(); return v; },
    cfg_param_padrao(db,a){ if(!isDono(db)) throw "Apenas o dono pode fazer isso"; const p=cfgParams(db).find(x=>x.chave===a.p_chave); if(!p) throw "Configuração desconhecida";
      cfgHist(db,"cfg_parametros",p.chave,p.valor,p.padrao,"padrao",null); p.valor=p.padrao; return p.valor; },
    cfg_historico_listar(db,a){ if(!isDono(db)) throw "Apenas o dono pode fazer isso"; const L=(db.cfg_historico||[]).filter(h=>!a.p_chave||h.chave===a.p_chave).sort((x,y)=>y.id-x.id); const o=a.p_offset||0; return L.slice(o,o+(a.p_limite||50)); },
    cfg_voltar(db,a){ if(!isDono(db)) throw "Apenas o dono pode fazer isso"; const h=(db.cfg_historico||[]).find(x=>x.id===a.p_hist); if(!h||h.antes==null) throw "Não há valor anterior para voltar";
      db.__acao="voltar"; if(h.origem==="cfg_parametros") rpcs.cfg_param_salvar(db,{p_chave:h.chave,p_valor:h.antes,p_motivo:"voltar #"+h.id}); else rpcs.cfg_salvar(db,{p_chave:h.chave,p_valor:h.antes}); return "ok"; },
    servico_soltar(db,a){ const u=me(db); const p=db.perfis.find(x=>x.user_id===u.id); if(!p||p.status!=="aprovado") throw "Seu cadastro precisa estar aprovado"; if(!p.envia) throw "Seu cadastro não está marcado para enviar serviços";
      const d=a.p; db.servicos=db.servicos||[]; const num=Math.max(0,...db.servicos.map(x=>x.numero||0))+1, id="s-"+num; db.servicos.push({id,numero:num,criado_por:u.id,retirada:d.retirada,paradas:d.paradas,km:d.km,minutos:d.minutos,veiculo:d.veiculo,valor:d.valor,agendado_para:d.agendado_para,obs:d.obs||null,forma_pag:d.forma_pag==="dinheiro"?"dinheiro":"pix",status:"aberto",criado_em:new Date().toISOString()}); return id; },
    servico_cancelar(db,a){ const s=(db.servicos||[]).find(x=>x.id===a.p_id&&x.criado_por===me(db).id&&x.status==="aberto"); if(!s) throw "Só dá para cancelar um serviço seu que ainda está aberto"; s.status="cancelado"; return "ok"; },
    servico_aumentar(db,a){ const s=(db.servicos||[]).find(x=>x.id===a.p_id&&x.criado_por===me(db).id); if(!s) throw "Serviço não encontrado"; if(s.status!=="aberto") throw "Só dá para aumentar o valor de um serviço que ainda está aberto"; if(!(a.p_valor>s.valor)) throw "O novo valor precisa ser maior que o atual"; s.valor_inicial=s.valor_inicial||s.valor; s.valor=a.p_valor; s.aumentado_em=new Date().toISOString(); s.aumentos=(s.aumentos||0)+1; return s.valor; },
    servicos_proximos(db,a){ const u=me(db); const p=db.perfis.find(x=>x.user_id===u.id); if(!p||p.status!=="aprovado") throw "Seu cadastro precisa estar aprovado"; if(!p.recebe) throw "Seu cadastro não está marcado para receber serviços"; if(!p.disponivel) throw "Ligue o botão Disponível para receber serviços";
      db.__loc=[a.p_lat,a.p_lon]; const dk=(a1,o1,a2,o2)=>{const R=6371,r=Math.PI/180,x=Math.sin((a2-a1)*r/2)**2+Math.cos(a1*r)*Math.cos(a2*r)*Math.sin((o2-o1)*r/2)**2;return 2*R*Math.asin(Math.sqrt(x));};
      return (db.servicos||[]).filter(s=>s.status==="aberto"&&s.criado_por!==u.id&&s.veiculo===p.veiculo).map(s=>{ const pe=db.perfis.find(x=>x.user_id===s.criado_por)||{}; return {...s,quem_envia:pe.marca_nome||pe.nome||null,distancia_km:Math.round(dk(a.p_lat,a.p_lon,s.retirada.la,s.retirada.lo)*10)/10}; }).filter(s=>s.distancia_km<=3).map(s=>{ const cs=(db.candidaturas||[]).filter(c=>c.servico_id===s.id&&c.status==="ativa"); return {...s,candidatos:cs.length,max_candidatos:3,eu_candidato:cs.some(c=>c.prestador_id===u.id)}; }).filter(s=>s.eu_candidato||s.candidatos<3).sort((x,y)=>x.distancia_km-y.distancia_km); },
    minha_disponibilidade(db,a){ const p=db.perfis.find(x=>x.user_id===me(db).id); p.disponivel=!!a.p_ligar; if(!a.p_ligar) (db.candidaturas||[]).forEach(c=>{ if(c.prestador_id===p.user_id&&c.status==="ativa") c.status="desistiu"; }); return p.disponivel; },
    servico_candidatar(db,a){ if(!(db.perfis.find(x=>x.user_id===me(db).id)||{}).disponivel) throw "Ligue o botão Disponível para receber serviços";
      { const f=docsFaltaPegar(db,me(db).id); if(f.length&&(cfgParams(db).find(x=>x.chave==="cadastro.exigir_docs_para_pegar")||{}).valor!==false) throw "Para pegar fretes, envie em Meu cadastro: "+(f.length>1?f.slice(0,-1).join(", ")+" e "+f[f.length-1]:f[0])+"."; } const u=me(db); db.candidaturas=db.candidaturas||[]; const s=db.servicos.find(x=>x.id===a.p_id); if(!s||s.status!=="aberto") throw "Este serviço não está mais aberto";
      if(db.candidaturas.some(c=>c.servico_id===a.p_id&&c.prestador_id===u.id&&c.status==="ativa")) return "ja";
      if(db.candidaturas.filter(c=>c.servico_id===a.p_id&&c.status==="ativa").length>=3) throw "Este serviço já tem 3 candidatos";
      db.candidaturas=db.candidaturas.filter(c=>!(c.servico_id===a.p_id&&c.prestador_id===u.id)); db.candidaturas.push({servico_id:a.p_id,prestador_id:u.id,status:"ativa",distancia_km:1.2,criado_em:new Date().toISOString()}); return "ok"; },
    servico_desistir(db,a){ const c=(db.candidaturas||[]).find(c=>c.servico_id===a.p_id&&c.prestador_id===me(db).id&&c.status==="ativa"); if(!c) throw "Você não tem candidatura ativa neste serviço"; c.status="desistiu"; return "ok"; },
    servico_candidatos(db,a){ return (db.candidaturas||[]).filter(c=>c.servico_id===a.p_id&&["ativa","escolhida"].includes(c.status)).map(c=>{ const p=db.perfis.find(x=>x.user_id===c.prestador_id)||{}; return {...c,nome:p.nome,veiculo:p.veiculo,modelo:p.modelo,placa:(p.placa||"").slice(0,3)+"-"+(p.placa||"").slice(-2),cidade:p.cidade,servicos_feitos:0,foto:((db.documentos||[]).filter(d=>d.user_id===c.prestador_id&&d.tipo==="selfie").slice(-1)[0]||{}).caminho||null}; }); },
    servico_escolher(db,a){ const s=db.servicos.find(x=>x.id===a.p_id&&x.criado_por===me(db).id); if(!s) throw "Serviço não encontrado"; if(s.status!=="aberto") throw "Este serviço já tem alguém escolhido";
      s.status="aceito"; s.pego_por=a.p_prestador; db.candidaturas.filter(c=>c.servico_id===a.p_id&&c.status==="ativa").forEach(c=>c.status=c.prestador_id===a.p_prestador?"escolhida":"recusada");
      db.mensagens=db.mensagens||[]; db.mensagens.push({id:db.mensagens.length+1,servico_id:a.p_id,autor:me(db).id,texto:"Serviço confirmado. Combine os detalhes da retirada por aqui.",criado_em:new Date().toISOString()}); return "ok"; },
    /* revisão 24/12: mapa/"quem vem" e saldo para quem solta (antes faltavam e a tela de acompanhar ficava sem o motoboy) */
    servico_mapa(db,a){ const s=(db.servicos||[]).find(x=>x.id===a.p_id); if(!s) throw "Serviço não encontrado"; const pf=db.perfis.find(x=>x.user_id===s.pego_por)||{};
      const r=s.retirada, alvo=!r.feito_em?r:(s.paradas.find(p=>!p.feito_em)||r);
      return {numero:s.numero,status:s.status,retirada:r,paradas:s.paradas,agora:new Date().toISOString(),trilha:[],
        motoboy:s.pego_por?{nome:pf.nome,tel:pf.telefone,placa:pf.placa,modelo:pf.modelo,veiculo:pf.veiculo}:null,
        moto:s.pego_por&&s.status!=="concluido"?{lat:alvo.la+0.006,lon:alvo.lo-0.004,em:new Date(Date.now()-20000).toISOString()}:null}; },
    meu_saldo(db){ return {isento:false,saldo:12,cfg:{cobrar:true,valor_credito:0.5,creditos_envia:2,creditos_pega:1}}; },
    /* pedidos do d-motoboy (revisão 24/12): versões simples, só para a demo não dar erro */
    meu_relatorio(db){ const u=me(db); return (db.servicos||[]).filter(s=>s.pego_por===u.id); },
    servico_desistir_aceito(db,a){ const u=me(db); const s=(db.servicos||[]).find(x=>x.id===a.p_id&&x.pego_por===u.id&&x.status==="aceito"); if(!s) throw "Só dá para desistir de um serviço aceito que ainda não começou";
      s.status="aberto"; s.pego_por=null; (db.candidaturas||[]).filter(c=>c.servico_id===s.id&&c.prestador_id===u.id).forEach(c=>c.status="desistiu"); return "ok"; },
    /* suporte (47/65/89 + 99): a conversa de cada usuário com a administração; lida = a outra ponta já abriu */
    suporte_listar(db,a){ const u=me(db), adm=supPode(db), alvo=adm?a.p_user:u.id; if(adm&&!alvo) throw "Escolha a conversa";
      (db.suporte||[]).forEach(m=>{ if(m.user_id===alvo&&!m.lida&&(adm?!m.de_admin:m.de_admin)) m.lida=true; });
      return (db.suporte||[]).filter(m=>m.user_id===alvo&&m.id>(a.p_depois||0)).map(m=>({id:m.id,de_admin:!!m.de_admin,texto:m.texto,criado_em:m.criado_em,tipo:m.tipo||"texto",midia:m.midia||null,atendente:m.atendente||null})); },
    suporte_enviar(db,a){ const u=me(db), adm=isAdmin(db); db.suporte=db.suporte||[]; const tp=a.p_tipo||"texto"; const t=String(a.p_texto||"").trim();
      if(tp==="texto"&&!t) throw "Escreva uma mensagem"; if(adm&&!a.p_user) throw "Escolha a conversa"; if(adm&&!supPode(db)) throw "Você não tem permissão para atender o suporte";
      const id=db.suporte.reduce((x,m)=>Math.max(x,m.id),0)+1;
      db.suporte.push({id,user_id:adm?a.p_user:u.id,autor:u.id,texto:tp==="texto"?t:(tp==="imagem"?"📷 Imagem":"🎤 Áudio"),tipo:tp,midia:a.p_midia||null,de_admin:adm,atendente:adm?supNome(db,u.id):null,lida:false,criado_em:new Date().toISOString()}); return id; },
    suporte_nao_lidas(db){ const u=me(db); if(!u) return 0; const L=db.suporte||[]; if(supPode(db)) return new Set(L.filter(m=>!m.de_admin&&!m.lida).map(m=>m.user_id)).size; return L.filter(m=>m.user_id===u.id&&m.de_admin&&!m.lida).length; },
    suporte_conversas(db){ if(!supPode(db)) throw "Você não tem permissão para ver esta tela"; const L=db.suporte||[];
      return [...new Set(L.map(m=>m.user_id))].map(uid=>{ const ms=L.filter(m=>m.user_id===uid), u=ms[ms.length-1], p=db.perfis.find(x=>x.user_id===uid)||{};
        return {user_id:uid,nome:p.nome,tipo:p.tipo,status:p.status,telefone:p.telefone,ultima:u.texto,ultima_em:u.criado_em,ultima_admin:!!u.de_admin,nao_lidas:ms.filter(m=>!m.de_admin&&!m.lida).length}; })
        .sort((x,y)=>(y.nao_lidas>0)-(x.nao_lidas>0)||(new Date(y.ultima_em)-new Date(x.ultima_em))); },
    suporte_assumir(db,a){ if(!supPode(db)) throw "Você não tem permissão para atender o suporte"; const u=me(db), nome=supNome(db,u.id); db.suporte=db.suporte||[];
      const s=db.suporte.filter(m=>m.user_id===a.p_user&&m.tipo==="sistema").pop();
      if(!s||s.autor!==u.id||Date.now()-new Date(s.criado_em)>30*60e3) db.suporte.push({id:db.suporte.reduce((x,m)=>Math.max(x,m.id),0)+1,user_id:a.p_user,autor:u.id,de_admin:true,texto:"👤 "+nome+" abriu a conversa",tipo:"sistema",atendente:nome,lida:true,criado_em:new Date().toISOString()});
      return nome; },
    suporte_painel(db,a){ if(!supPode(db)) throw "Você não tem permissão para ver esta tela"; const f=a.p_filtro||"todas"; if(!["todas","nao_respondidas","urgentes","motoboys","empresas","online"].includes(f)) throw "Filtro inválido";
      const q=String(a.p_q||"").trim().toLowerCase(), qd=q.replace(/\D/g,""), lim=Math.min(300,Math.max(1,a.p_limite||100)), L=db.suporte||[];
      const base=q?db.perfis.filter(p=>(p.nome||"").toLowerCase().includes(q)||(p.marca_nome||"").toLowerCase().includes(q)||(p.email||"").toLowerCase().includes(q)||(qd.length>=4&&String(p.telefone||"").replace(/\D/g,"").includes(qd))).map(p=>p.user_id)
        :[...new Set(L.map(m=>m.user_id).concat((db.suporte_marcas||[]).filter(x=>x.fixada).map(x=>x.user_id)))];
      let linhas=supLinhas(db,base); const on=db.perfis.filter(p=>supOnline(p)&&(!q||base.includes(p.user_id)));
      const cont={todas:linhas.filter(x=>x.tem_conversa).length,nao_respondidas:linhas.filter(x=>x.espera_desde).length,urgentes:linhas.filter(x=>x.prioridade==="urgente").length,
        motoboys:linhas.filter(x=>x.tem_conversa&&x.tipo==="prestador").length,empresas:linhas.filter(x=>x.tem_conversa&&x.tipo==="contratante").length,nao_lidas:linhas.filter(x=>x.nao_lidas>0).length,online:on.length};
      if(f==="online") linhas=supLinhas(db,on.sort((x,y)=>new Date(y.visto_em)-new Date(x.visto_em)).slice(0,lim).map(p=>p.user_id));
      const rk={urgente:0,alta:1,normal:2,respondida:3,nenhuma:4}, t=x=>x?new Date(x).getTime():null;
      linhas=linhas.filter(x=>f==="todas"?(x.tem_conversa||q):f==="nao_respondidas"?x.espera_desde:f==="urgentes"?x.prioridade==="urgente":f==="motoboys"?x.tipo==="prestador"&&(x.tem_conversa||q):f==="empresas"?x.tipo==="contratante"&&(x.tem_conversa||q):true)
        .sort((x,y)=>(y.fixada-x.fixada)||(rk[x.prioridade]-rk[y.prioridade])||((t(x.espera_desde)??9e15)-(t(y.espera_desde)??9e15))||((t(y.ultima_em)??0)-(t(x.ultima_em)??0))||String(x.nome).localeCompare(String(y.nome))).slice(0,lim);
      const c=supLim(db); return {agora:new Date().toISOString(),filtro:f,limites:{alta:c[0],urgente:c[1]},contagens:cont,conversas:linhas}; },
    suporte_cabecalho(db,a){ if(!supPode(db)) throw "Você não tem permissão para ver esta tela"; const p=db.perfis.find(x=>x.user_id===a.p_user); if(!p) throw "Cadastro não encontrado";
      const l=supLinhas(db,[a.p_user])[0], mk=(db.suporte_marcas||[]).find(x=>x.user_id===a.p_user)||{};
      return {...l,email:p.email,cidade:p.cidade,veiculo:p.veiculo,placa:p.placa,envia:!!p.envia,recebe:!!p.recebe,bloqueio_motivo:p.status==="bloqueado"?(p.bloqueio_motivo||"bloqueado"):null,
        lidas_ate:(db.suporte||[]).filter(m=>m.user_id===a.p_user&&m.de_admin&&m.tipo!=="sistema"&&m.lida).reduce((x,m)=>Math.max(x,m.id),0),
        fixada_por:mk.fixada?supNome(db,mk.fixada_por):null,resolvida_por:mk.resolvida_em?supNome(db,mk.resolvida_por):null,
        fretes:(db.servicos||[]).filter(s=>(s.pego_por===a.p_user||s.criado_por===a.p_user)&&["aberto","aceito","em_andamento"].includes(s.status)).slice(0,5).map(s=>({id:s.id,numero:s.numero,status:s.status,papel:s.pego_por===a.p_user?"pegou":"soltou"}))}; },
    suporte_marcar(db,a){ if(!supPode(db)) throw "Você não tem permissão para atender o suporte"; if(!db.perfis.some(x=>x.user_id===a.p_user)) throw "Cadastro não encontrado";
      if(a.p_fixar==null&&a.p_resolver==null) throw "Nada para mudar"; db.suporte_marcas=db.suporte_marcas||[]; const u=me(db), agora=new Date().toISOString();
      let mk=db.suporte_marcas.find(x=>x.user_id===a.p_user); if(!mk){ mk={user_id:a.p_user,fixada:false}; db.suporte_marcas.push(mk); }
      if(a.p_fixar!=null){ mk.fixada=!!a.p_fixar; mk.fixada_por=a.p_fixar?u.id:null; }
      if(a.p_resolver===true){ mk.resolvida_em=agora; mk.resolvida_por=u.id; (db.suporte||[]).forEach(m=>{ if(m.user_id===a.p_user&&!m.de_admin) m.lida=true; }); }
      else if(a.p_resolver===false){ mk.resolvida_em=null; mk.resolvida_por=null; }
      return rpcs.suporte_cabecalho(db,{p_user:a.p_user}); },
    avisos_novos(db,a){ return {ult:0,itens:[]}; },
    comunicados_abertos(db){ return []; },
    disp_token_criar(db){ return "demo-token"; },
    servicos_previsoes(db,a){ const o={}; (a.p_ids||[]).forEach(id=>{ const s=(db.servicos||[]).find(x=>x.id===id); if(!s) return; const t=m=>new Date(Date.now()+m*60000).toISOString();
      o[id]={status:s.status,gps:true,minutos_rota:s.minutos||12,retirada:{e:s.retirada.e,prev:s.status==="aberto"?null:(s.retirada.feito_em?null:t(9)),real:s.retirada.feito_em||null},entregas:s.paradas.map((p,i)=>({e:p.e,prev:s.status==="aberto"?null:(p.feito_em?null:t(25+i*10)),real:p.feito_em||null}))}; }); return o; },
    meu_pix(db,a){ const p=db.perfis.find(x=>x.user_id===me(db).id); if(!p) throw "Complete seu cadastro primeiro"; Object.assign(p,{pix_tipo:a.p_dados.pix_tipo,pix_chave:a.p_dados.pix_chave,pix_nome:a.p_dados.pix_nome,pix_banco:a.p_dados.pix_banco}); return "ok"; },
    veiculos_liberados(db){ const r=(db.config_sistema||[]).find(x=>x.chave==="veiculos"); const v=r?r.valor:{moto:true,carro:false,utilitario:false,caminhao:false}; return {...Object.fromEntries(VEIC_LISTA.map(k=>[k,false])),...v}; },
    minha_posicao(db,a){ return true; },
    meus_ajustes(db,a){ const p=db.perfis.find(x=>x.user_id===me(db).id); if(!p) throw "Seu cadastro precisa estar aprovado"; if(!(a.p_quer||[]).length) throw "Escolha pelo menos um tipo de serviço"; p.quer_veiculos=a.p_quer; return "ok"; },
    adm_uso(db,a){ if(!isAdmin(db)) throw "Apenas administradores"; if(!a.p_envia&&!a.p_recebe) throw "O cadastro precisa enviar, receber ou os dois"; const p=db.perfis.find(x=>x.user_id===a.p_user); if(!p) throw "Cadastro não encontrado"; if(a.p_recebe&&!p.veiculo) throw "Para receber serviços o cadastro precisa ter veículo"; p.envia=a.p_envia; p.recebe=a.p_recebe; return "ok"; },
    meu_uso_envia(db,a){ const p=db.perfis.find(x=>x.user_id===me(db).id); if(!p) throw "Cadastro não encontrado"; if(p.status!=="aprovado") throw "Seu cadastro precisa estar aprovado"; if(!a.p_ligar&&!p.recebe) throw "Seu cadastro é só de envio"; p.envia=a.p_ligar; return "ok"; },
    servico_pix(db,a){ const s=db.servicos.find(x=>x.id===a.p_id); if(!s||(s.criado_por!==me(db).id&&!isAdmin(db))) throw "Serviço não encontrado"; if(s.status!=="concluido") throw "O PIX aparece quando o serviço for concluído";
      const p=db.perfis.find(x=>x.user_id===s.pego_por)||{}; return {quem:p.nome,pix_tipo:p.pix_tipo,pix_chave:p.pix_chave,pix_nome:p.pix_nome,pix_banco:p.pix_banco,telefone:p.telefone,valor:Number(s.valor)+Number(s.espera_valor||0),frete:s.valor,espera:s.espera_valor||0,pago_em:s.pago_em||null,recebido_em:s.recebido_em||null,comprovante:s.pag_comprovante||null,forma_pag:s.forma_pag||"pix"}; },
    servico_paguei(db,a){ const s=db.servicos.find(x=>x.id===a.p_id&&x.criado_por===me(db).id); if(!s) throw "Serviço não encontrado"; if(s.status!=="concluido") throw "O serviço ainda não foi concluído"; if(s.recebido_em) throw "O recebimento já foi confirmado";
      if(a.p_comprovante&&!a.p_comprovante.startsWith(s.id+"/")) throw "Comprovante inválido"; s.pago_em=s.pago_em||new Date().toISOString(); if(a.p_comprovante) s.pag_comprovante=a.p_comprovante; return "ok"; },
    servico_recebi(db,a){ const s=db.servicos.find(x=>x.id===a.p_id); if(!s||(s.pego_por!==me(db).id&&!isAdmin(db))) throw "Serviço não encontrado"; s.recebido_em=s.recebido_em||new Date().toISOString(); return "ok"; },
    servico_nao_recebi(db,a){ const s=db.servicos.find(x=>x.id===a.p_id&&x.pego_por===me(db).id); if(!s) throw "Serviço não encontrado"; if(s.recebido_em) throw "Você já confirmou o recebimento deste serviço"; s.nao_recebi_em=new Date().toISOString(); s.nao_recebi_obs=a.p_obs||null; return "ok"; },
    minhas_baixas_pendentes(db){ const u=me(db); return (db.servicos||[]).filter(s=>s.pego_por===u.id&&s.status==="concluido"&&!s.recebido_em&&!s.nao_recebi_em&&Date.now()-new Date(s.concluido_em)>48*3600e3).length; },
    adm_alertas_pagamento(db){ if(!isAdmin(db)) throw "Apenas administradores"; return (db.servicos||[]).filter(s=>s.status==="concluido"&&!s.recebido_em&&(s.nao_recebi_em||Date.now()-new Date(s.concluido_em)>48*3600e3)).map(s=>{ const pe=db.perfis.find(x=>x.user_id===s.criado_por)||{}, pp=db.perfis.find(x=>x.user_id===s.pego_por)||{};
      return {id:s.id,numero:s.numero,tipo:s.nao_recebi_em?"nao_recebi":"sem_baixa",quem_enviou:pe.nome,quem_pegou:pp.nome,tel_enviou:pe.telefone,tel_pegou:pp.telefone,valor:Number(s.valor)+Number(s.espera_valor||0),concluido_em:s.concluido_em,pago_em:s.pago_em||null,pag_comprovante:s.pag_comprovante||null,nao_recebi_em:s.nao_recebi_em||null,nao_recebi_obs:s.nao_recebi_obs||null}; }); },
    meus_trabalhos(db){ const u=me(db); return (db.candidaturas||[]).filter(c=>c.prestador_id===u.id&&["ativa","escolhida","recusada"].includes(c.status)).map(c=>{ const s=db.servicos.find(x=>x.id===c.servico_id); const pe=db.perfis.find(x=>x.user_id===s.criado_por)||{}; return {...s,minha:c.status,quem_enviou:pe.marca_nome||pe.nome||null}; }); },
    chat_listar(db,a){ const u=me(db); const s=db.servicos.find(x=>x.id===a.p_id); if(!s||!(s.criado_por===u.id||s.pego_por===u.id||isAdmin(db))) throw "Conversa não encontrada";
      return (db.mensagens||[]).filter(m=>m.servico_id===a.p_id&&m.id>(a.p_depois||0)).map(m=>{ const p=db.perfis.find(x=>x.user_id===m.autor); return {...m,nome:p?p.nome:"RL",papel:m.autor===s.criado_por?"enviou":m.autor===s.pego_por?"pegou":"rl"}; }); },
    chat_enviar(db,a){ const u=me(db); const s=db.servicos.find(x=>x.id===a.p_id); if(!s||!(s.criado_por===u.id||s.pego_por===u.id||isAdmin(db))) throw "Conversa não encontrada"; if(!s.pego_por) throw "O chat abre quando alguém for escolhido para o serviço";
      db.mensagens=db.mensagens||[]; const id=db.mensagens.length+1; db.mensagens.push({id,servico_id:a.p_id,autor:u.id,texto:a.p_texto,criado_em:new Date().toISOString()}); return id; },
    servico_iniciar(db,a){ const u=me(db); const s=db.servicos.find(x=>x.id===a.p_id&&x.pego_por===u.id); if(!s) throw "Serviço não encontrado"; if(s.status==="aceito"){ s.status="em_andamento"; s.rastreio_ver="v".repeat(32); s.iniciado_em=new Date().toISOString(); } return {moto:"m".repeat(32),ver:s.rastreio_ver}; },
    servico_meu_rastreio(db,a){ const s=db.servicos.find(x=>x.id===a.p_id&&x.pego_por===me(db).id&&x.status==="em_andamento"); return s?{moto:"m".repeat(32),ver:s.rastreio_ver}:null; },
    rastreio_posicao(db,a){ db.__pos=(db.__pos||0)+1; return "ok"; },
    servico_chegou(db,a){ const s=db.servicos.find(x=>x.id===a.p_id&&x.pego_por===me(db).id); if(s.status!=="em_andamento") throw "Inicie o serviço primeiro"; const p=a.p_ponto===0?s.retirada:s.paradas[a.p_ponto-1];
      if(a.p_ponto>0&&!s.retirada.feito_em) throw "Faça a retirada primeiro"; if(!p.chegou_em) p.chegou_em=new Date(Date.now()-(db.__atraso||0)*60000).toISOString(); return "ok"; },
    servico_retirada(db,a){ const s=db.servicos.find(x=>x.id===a.p_id&&x.pego_por===me(db).id); const r=s.retirada; r.feito_em=new Date().toISOString(); r.nome=a.p_nome; r.chegou_em=r.chegou_em||r.feito_em;
      r.espera_min=Math.max(0,Math.ceil((new Date(r.feito_em)-new Date(r.chegou_em))/60000)-15); s.espera_min=(s.espera_min||0)+r.espera_min; s.espera_valor=s.espera_min*0.5; return "ok"; },
    servico_entrega(db,a){ const s=db.servicos.find(x=>x.id===a.p_id&&x.pego_por===me(db).id); if(!s.retirada.feito_em) throw "Faça a retirada primeiro"; if(String(a.p_rg).replace(/\W/g,"").length<5) throw "Digite o RG de quem recebeu";
      const p=s.paradas[a.p_ponto-1]; p.feito_em=new Date().toISOString(); p.nome=a.p_nome; p.rg=String(a.p_rg).replace(/\W/g,"").toUpperCase(); p.chegou_em=p.chegou_em||p.feito_em; p.espera_min=0;
      if(s.paradas.every(x=>x.feito_em)){ s.status="concluido"; s.concluido_em=new Date().toISOString(); return "concluido"; } return "ok"; },
    rastreio_varios(db,a){ return (db.__rast||[]).filter(r=>a.p_vers.includes(r.v)); },
    adm_motoboys(db){ if(!isAdmin(db)) throw "Apenas administradores"; return window.DEMO_FROTA?window.DEMO_FROTA(db):(db.__motoboys||[]); },
    adm_servicos(db){ if(!isAdmin(db)) throw "Apenas administradores"; return (db.servicos||[]).map(s=>{ const pe=db.perfis.find(x=>x.user_id===s.criado_por)||{}, pp=db.perfis.find(x=>x.user_id===s.pego_por)||{};
      return {...s,quem_enviou:pe.nome,quem_pegou:pp.nome||null,candidatos:(db.candidaturas||[]).filter(c=>c.servico_id===s.id&&["ativa","escolhida"].includes(c.status)).length,mensagens:(db.mensagens||[]).filter(m=>m.servico_id===s.id).length}; }); },
    listar_usuarios(db){ return db.membros.filter(m=>!["prestador","contratante"].includes(m.papel)).map(m=>({...m,liberado:true,criado_em:new Date().toISOString()})); },
  };
  window.supabase={createClient(){
    return {
      auth:{
        onAuthStateChange(){ return {data:{subscription:{unsubscribe(){}}}}; },
        async getSession(){ return {data:{session:load().session}}; },
        async signUp({email}){ const db=load(); if(db.users.some(u=>u.email===email)) return err("User already registered"); const u={id:uid(),email}; db.users.push(u); db.session={user:u}; save(db); return {data:{session:db.session},error:null}; },
        async signInWithPassword({email}){ const db=load(); const u=db.users.find(u=>u.email===email); if(!u) return err("Invalid login credentials"); db.session={user:u}; save(db); return {data:{session:db.session},error:null}; },
        async signOut(){ const db=load(); db.session=null; save(db); return {error:null}; },
        async resetPasswordForEmail(){ return {error:null}; }, async updateUser(){ return {error:null}; }
      },
      from(t){ return new Q(t); },
      async rpc(n,a){ const db=load(), antes=JSON.stringify(db); try{ if(!rpcs[n]) return {data:null,error:null}; const r=rpcs[n](db,a||{}); if(JSON.stringify(db)!==antes) save(db); return {data:r,error:null}; }catch(e){ return err(String(e.message||e)); } },
      storage:{ from(bk){ return {
        async upload(path,blob){ const db=load(); const u=me(db); if(bk!=="pagamentos"&&!path.startsWith(u.id+"/")) return err("rls"); db.storage[path]={size:blob.size,type:blob.type}; save(db); return {data:{path},error:null}; },
        async remove(paths){ const db=load(); paths.forEach(p=>delete db.storage[p]); save(db); return {data:null,error:null}; },
        async createSignedUrl(path){ return {data:{signedUrl:"data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg'/>"},error:null}; },
        async createSignedUrls(paths){ return {data:paths.map(p=>({signedUrl:/\.pdf$/.test(p)?"data:application/pdf;base64,JVBERi0=":"data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='300' height='180'><rect width='300' height='180' fill='%23e5e7eb'/><text x='150' y='95' font-size='18' text-anchor='middle'>"+encodeURIComponent(p.split('/')[1])+"</text></svg>"})),error:null}; }
      }; } },
      channel(){ const c={on(){return c;},subscribe(){return c;}}; return c; }, removeChannel(){}
    };
  }};
})();
