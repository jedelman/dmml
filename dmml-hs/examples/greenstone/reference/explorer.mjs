// The Greenstone world map explorer's rules and seeded generator, extracted verbatim from the map artifact
// (claude-memory drafts/greenstone/world-map.html, v13, extracted 2026-12-02). The prose and the map are the source of
// truth; this copy lets the harness run the explorer for any seed. Regenerate it whenever the map changes.
function reach(G,hold){
  const seen=new Set([G.start]); let grew=true;
  while(grew){ grew=false;
    for(const [a,b,req] of G.edges){ for(const [u,v] of [[a,b],[b,a]]){ if(seen.has(u)&&!seen.has(v)&&G.ok(req,hold)){ seen.add(v); grew=true; } } } }
  return seen;
}
function spine(G){
  const copy=h=>structuredClone(h);
  const hold=G.initial(); const steps=[{hold:copy(hold),note:G.firstNote,seen:reach(G,hold),burns:[]}];
  for(let guard=0;guard<40;guard++){
    const seen=reach(G,hold); let gained=null;
    for(const g of G.gains){ if(hold.done.has(g.id)) continue; if(seen.has(g.at) && (!g.need||g.need(hold))){ gained=g; break; } }
    if(!gained) break;
    hold.done.add(gained.id); gained.apply(hold); G.after&&G.after(hold,reach(G,hold)); G.turn&&G.turn(hold);
    steps.push({hold:copy(hold),note:gained.note,seen:reach(G,hold),burns:[...(hold.ledger||[])]});
  }
  return steps;
}

/* ======== Greenstone ======== */
const GRID=[
 'bbbrrrRRRRhHHHHB',
 'bbgrrRRRRRhHHHHB',
 'mmmFFFLLLLhHTHHB',
 'mcmFFFLLLLaffHkB',
 'mmmFFFLLLLhffkkB',
 'eeeeeeeeeeheeeeB',
 'lllllllMpphkknkB',
 'lllllllpiphkkkkB'];
const CODE={b:'barrows',g:'glow',r:'rookery',R:'ridge',h:'holloway',H:'hill',m:'mistwood',c:'coppice',F:'fields',L:'library',a:'ashbridge',f:'hillfoot',k:'carr',e:'hedge',l:'lammas',M:'mill',p:'mill',i:'heron',n:'carr',T:'barn',B:'burning'};
const BADGES={stacks:['H4','↓','the stacks'],tower:['I4','↑','tower'],underhedge:['E6','↓','underhedge'],culvert:['K7','↓','culvert'],barrowhalls:['B1','↓','barrow halls'],springhead:['M2','↓','springhead'],pollard:['N7','↓','great pollard'],granary:['M1','↑','granary'],barnloft:['M3','↑','barn loft']};
const TOOLS=[['billhook','Billhook'],['lantern','Glow-worm lantern'],['book','Mistwood book'],['pole','Hazel pole'],['mattock','Mattock'],['coracle','Coracle'],['rope','Nettle rope'],['call','Jackdaw call']];
const GS={start:'library',
  edges:[['library','fields'],['library','hedge'],['library','holloway'],['library','mill'],['mill','lammas'],['hedge','lammas'],['hedge','fields'],['fields','rookery'],['rookery','barrows'],['barrows','glow'],
    ['fields','mistwood','billhook'],['lammas','mistwood','billhook'],['mistwood','coppice','book'],['hedge','underhedge','billhook'],['library','stacks','lantern'],
    ['barrows','barrowhalls','pole+lantern'],['library','ashbridge'],['holloway','ashbridge','pole'],['ashbridge','hillfoot','buzzard'],['hillfoot','hill','pole'],['hill','barn'],['barn','barnloft','rope'],
    ['holloway','culvert','mattock'],['underhedge','culvert','mattock'],['culvert','carr'],['hedge','carr','road'],['mill','heron','coracle'],['carr','pollard','coracle'],
    ['pollard','springhead','lantern'],['library','tower','rope'],['rookery','ridge','rope'],['ridge','hill'],['carr','burning','phase>0'],['hillfoot','burning','phase>0'],
    ['springhead','granary','rope+phase3'],['barn','granary','phase3'],['tower','rookery','call'],['tower','pollard','call'],['tower','barrows','call'],['tower','mill','call']],
  ok(req,h){ if(!req) return true; return req.split('+').every(r=> r==='road'?!h.roadBurnt : r==='phase<2'?h.phase<2 : r==='phase>0'?h.phase>0 : r==='phase3'?h.phase>=3 : r==='buzzard'?h.done.has('buzzard') : h.items.has(r)); },
  initial(){ return {items:new Set(),phase:0,pieces:0,done:new Set(),spring:false,burnt:new Set(['burning']),burntBy:{},crews:{edge:'burning',hill:'hill',mill:'mill',culvert:'culvert',bridge:'ashbridge',halls:'barrowhalls',holme:'heron',pollard:'pollard',loft:'barnloft'},left:{},feasts:0,arrears:new Set(),lost:new Set(),roadBurnt:false,ledger:[],book:[],members:this.generate(this.seed)}; },
  firstNote:['The page wakes in the Library','Most of the surface is open from the first minute: the north fields, Lammas Field, the mill, the rookery, the barrows, the holloway’s floor, and the ash bridge, where the Buzzard waits. The doors are what’s hidden.'],
  gains:[
    {id:'lantern',at:'glow',apply:h=>h.items.add('lantern'),note:['Glow-worms in the barrow meadow','A lantern of borrowed light. The stacks under the Library can be read now, and dark places are no longer closed.']},
    {id:'gnaw',at:'mill',apply:h=>{h.items.add('billhook');h.pieces++;},note:['Gnaw falls at the mill','His billhook is a hedger’s tool. It lays brambles open, so the Underhedge and the Mistwood’s edge are in.']},
    {id:'book',at:'stacks',need:h=>h.items.has('lantern'),apply:h=>h.items.add('book'),note:['A book returned to the Library','Its pages hold the Mistwood’s path, and returning it puts that knowledge on the shelf for everybeast. Knowledge opens the coppice.']},
    {id:'pole',at:'coppice',apply:h=>h.items.add('pole'),note:['A hazel pole from the coppice','It vaults the holloway’s ruts, the barrow moat and the puzzles up Tithe Hill, and it fights at reach: the Buzzard dreads it.']},
    {id:'buzzard',at:'ashbridge',apply:h=>{h.pieces++;},note:['The Buzzard is driven off the ash bridge','The foot of Tithe Hill opens across the gorge; the way up wants the pole. Skill alone gets you across, not deep. Two pieces of Mercy are home, and smoke rises in the east: phase one.']},
    {id:'rat',at:'culvert',apply:h=>{h.pieces++;h.items.add('coracle');},note:['The Rat King unties','The rats were knotted to one another by their tails. Untied, they come to the Library, and the marsh folk weave you a coracle.']},
    {id:'rope',at:'library',need:h=>h.pieces>=3,apply:h=>h.items.add('rope'),note:['The hedge folk plait a rope','Three captains are down and enough beasts live at the Library to make one. It climbs the tower, the barn and the scar, and later it rings Mercy.']},
    {id:'call',at:'tower',apply:h=>h.items.add('call'),note:['The jackdaws in the tower','Their call carries you between perches: tower, rookery, barrows, mill, great pollard. The world shrinks.']},
    {id:'horn',at:'barnloft',apply:h=>{h.pieces++;},note:['Hollowhorn falls in the barn loft','The barn owl kept the rafters. The barn below is all traps.']},
    {id:'ninefold',at:'barrowhalls',apply:h=>{h.items.add('mattock');h.pieces++;},note:['Ninefold falls in the barrow halls','A mattock from the old adder’s hoard. It digs the culvert grate free and breaks old masonry.']},
    {id:'still',at:'heron',apply:h=>{h.pieces++;},note:['Stillwater on Heronsholme','The island you could see from the Library walls since the start.']},
    {id:'brack',at:'pollard',apply:h=>{h.pieces++;},note:['Brackwater in the great pollard','The hollow trunk goes down, past where light reaches.']},
    {id:'spring',at:'springhead',apply:h=>{h.spring=true;},note:['The Springhead','The commons’ water rises right under the granary. Tally learns you’ve found it: phase two.']},
    {id:'smoke',at:'burning',apply:h=>{h.pieces++;},note:['Old Smoke at the edge of the fire','The eighth piece. Mercy can be cast again: phase three. The sky stays red, the crews come for the Library, and the granary doors open.']},
    {id:'tally',at:'granary',apply:h=>{},note:['The granary','In by the front doors through the crews, or up the old well from the spring. Tally and his magpie, then the rope.']},
  ],
  after(h){ h.phase = h.pieces>=8?3 : h.spring?2 : h.pieces>=2?1 : 0; },
  /* Tally's crews set the fires (Jason, 2026-12-01: "It should expand via Tally's gangs").
     Fire goes where a crew walks, for a reason. Crews keep to roads: free ways, never a tool
     or a gap the commons cut, never through the Library. The phase says what Tally dares:
     Ash, he answers each foreman you beat by burning that ground (or round it, if it won't
     burn); Embers, he burns the east hedge road; Red sky, what stands at the Library's gates.
     The nearest crew takes the nearest job. The same rule runs in DMML (custom/burning). */
  fuel:{hedge:'hedge',underhedge:'hedge',lammas:'grass',fields:'grass',barrows:'grass',glow:'grass',hillfoot:'grass',rookery:'dead elms',mistwood:'wood',coppice:'wood',pollard:'wood',ashbridge:'the ash trunk',carr:'reeds',heron:'reeds'},
  foremen:{gnaw:'mill',buzzard:'ashbridge',ninefold:'barrowhalls',horn:'barnloft',rat:'culvert',still:'heron',brack:'pollard',smoke:'burning'},
  crewNames:{edge:'the fire crew',hill:'the hill crew',mill:'the mill crew',culvert:'the culvert crew',bridge:'the bridge crew',halls:'the barrow crew',holme:'the holme crew',pollard:'the pollard crew',loft:'the loft crew'},
  /* Seeded actors (Jason, 2026-12-02): "seed a random graph of NPCs so that the player isn't just memorizing
     a map of attitutdes"; "Crises should alter attitudes deterministically, but the seeded attitudes can be
     random." Each crew's members get a motive and a people from the world's stored seed. Each leans toward
     one pole: tally, home or common. A boss's fall and a crew burning a member's own people's place are
     crises, applied in a fixed order. A crew acts only while a member still leans Tally. The same generator
     wrote dmml's world/70-seeded.dmml. */
  seed:25067,
  /* Captains are axes (Jason, 2026-12-02). Gnaw hunger, Chatterjack plunder, the Rat King conformity, Old Smoke
     revenge, the Buzzard opportunism, Ninefold dominance (only the tough get in), Stillwater anti-sociality,
     Brackwater kin, Hollowhorn a blend of dominance and anti-sociality who himself is hungry and eats his crew.
     The seed makes a horde. Each beast weighs every axis, is tough or not, and may have a sibling. It joins the
     captain it is most compatible with, and acts on its two strongest axes. Life paths come from the
     contradictions: "until Hollowhorn eats your brother"; "you might not be tough enough to join Ninefold's crew". */
  axes:['dominance','hunger','plunder','conformity','revenge','kin','opportunism','antisocial'],
  draws:{smoke:['revenge'],chatterjack:['plunder'],gnaw:['hunger'],rat:['conformity'],buzzard:['opportunism'],ninefold:['dominance'],still:['antisocial'],brack:['kin'],horn:['dominance','antisocial']},
  crewOf:{smoke:'edge',chatterjack:'hill',gnaw:'mill',rat:'culvert',buzzard:'bridge',ninefold:'halls',still:'holme',brack:'pollard',horn:'loft'},
  peoples:['hedge','carr','delvers','hares','sleepers'],
  moves:{dominance:{followsStrength:1,intimidated:1},hunger:{takesBribes:1},plunder:{robs:1},conformity:{followsCrowd:1},revenge:{},kin:{goesHome:1},opportunism:{takesBribes:1,drifts:1},antisocial:{}},
  homeOf:{hedge:'hedge',lammas:'hedge',carr:'carr',heron:'carr',pollard:'carr',fields:'hares',barrows:'delvers',coppice:'sleepers',mistwood:'sleepers'},
  bosses:{edge:'smoke',hill:'chatterjack',mill:'gnaw',culvert:'rat',bridge:'buzzard',halls:'ninefold',holme:'still',pollard:'brack',loft:'horn'},
  tells:{dominance:'shoves the smaller ones aside and watches the boss',hunger:'grumbles, thin, with an eye on your satchel',plunder:'weighs everything you carry',conformity:'does what the one beside it does',revenge:'stares at you and does not look away',kin:'talks of home and looks toward ',opportunism:'drifts at the edge of things, watching for the weak',antisocial:'sits apart and answers nobeast'},
  homeWords:{hedge:'the hedge',carr:'the reeds',delvers:'the barrows',hares:'the downs',sleepers:'the coppice'},
  rng(seed){ let a=seed>>>0; return ()=>{ a=(a+0x6D2B79F5)>>>0; let t=a; t=Math.imul(t^(t>>>15),t|1); t^=t+Math.imul(t^(t>>>7),t|61); return ((t^(t>>>14))>>>0)/4294967296; }; },
  generate(seed){ const r=this.rng(seed), out={}, count={}, n=20+Math.floor(r()*9), last={};
    for(let i=0;i<n;i++){ const w=this.axes.map(()=>r()), people=this.peoples[Math.floor(r()*this.peoples.length)], tough=r()<.5, sib=r()<.35;
      const order=[...this.axes].sort((x,y)=>w[this.axes.indexOf(y)]-w[this.axes.indexOf(x)]);
      const fit=c=>this.draws[c].reduce((t,a)=>t+w[this.axes.indexOf(a)],0)/this.draws[c].length;
      const ranked=Object.keys(this.draws).sort((x,y)=>fit(y)-fit(x)||(x<y?-1:1));
      let captain=ranked[0], rejected=null; if(captain==='ninefold'&&!tough){ rejected='ninefold'; captain=ranked[1]; }
      const crew=this.crewOf[captain]; count[crew]=(count[crew]||0)+1; const id=crew+count[crew];
      out[id]={crew,motive:order[0],also:order[1],people,tough,rejected,sibling:null,leans:'tally',tell:this.tells[order[0]]+(order[0]==='kin'?this.homeWords[people]:'')};
      if(sib&&last[people]){ out[id].sibling=last[people]; out[last[people]].sibling=out[last[people]].sibling||id; }
      last[people]=id; }
    return out; },
  larder(seed){ const r=this.rng(seed^0x5eed); return 1+Math.floor(r()*2); },
  willing(h,c){ return Object.values(h.members).some(m=>m.crew===c&&m.leans==='tally'); },
  feast(h){ // each phase turn, Hollowhorn (standing, and hungry himself) eats the first beast of his crew
    while(h.feasts<h.phase){ h.feasts++; if(h.done.has('horn')) continue;
      const id=Object.keys(h.members).sort().find(k=>h.members[k].crew==='loft'); if(!id) continue;
      const m=h.members[id]; m.crew=null; m.leans='eaten'; h.ledger.push(`Hollowhorn eats ${id} of his own crew`); }
  },
  crises(h){ // deterministic, to a fixpoint, in id order
    for(let changed=true;changed;){ changed=false;
      for(const id of Object.keys(h.members).sort()){ const m=h.members[id]; if(!m.crew||m.leans!=='tally') continue; const mv=this.moves[m.motive], crew=m.crew, boss=this.bosses[crew];
        const weighsKin=m.motive==='kin'||m.also==='kin';
        let to=null, why='';
        if(m.sibling && h.members[m.sibling].leans==='eaten' && weighsKin){ to='home'; why=`has second thoughts and goes home: Hollowhorn ate its sibling ${m.sibling}`; }
        else if(mv.followsStrength && h.done.has(boss)){ to='common'; why='follows you now its boss has fallen'; }
        else if(mv.drifts && h.done.has(boss)){ m.crew='hill'; h.left[crew]=true; h.ledger.push(`${id} of ${this.crewNames[crew]} (${m.motive}) drifts to the hill crew, where the getting is good`); changed=true; continue; }
        else if(mv.goesHome){ const home=Object.keys(this.homeOf).sort().find(p=>this.homeOf[p]===m.people && h.burntBy[p]===crew); if(home){ to='home'; why=`goes home: its own crew burnt ${this.placeNames[home]}`; } }
        else if(mv.followsCrowd && h.left[crew]){ to='common'; why='leaves too, now one of its crew has gone'; }
        if(to){ h.ledger.push(`${id} of ${this.crewNames[crew]} (${m.motive}) ${why}`); m.leans=to; m.crew=null; h.left[crew]=true; changed=true; } } }
  },
  foremanAt:{mill:'Gnaw',ashbridge:'the Buzzard',barrowhalls:'Ninefold',barnloft:'Hollowhorn',culvert:'the Rat King',heron:'Stillwater',pollard:'Brackwater',burning:'Old Smoke'},
  placeNames:{hedge:'the Long Hedge',underhedge:'the Underhedge',lammas:'Lammas Field',fields:'the North Fields',barrows:'the Barrows',glow:'the glow-worm meadow',hillfoot:'the foot of Tithe Hill',rookery:'the Rookery',mistwood:'the Mistwood',coppice:'the coppice',pollard:'the great pollard',ashbridge:'the ash bridge',carr:'the Carr',heron:'Heronsholme',mill:'the mill',barrowhalls:'the barrow halls',barnloft:'the barn loft',culvert:'the culvert',burning:'the fire’s edge'},
  road(req,h){ if(!req) return true; return req.split('+').every(r=> r==='road'?!h.roadBurnt : r==='phase>0'?h.phase>0 : r==='phase3'?h.phase>=3 : r==='buzzard'?h.done.has('buzzard') : false); },
  roadsFrom(h,p){ const out=new Set(); for(const [a,b,req] of this.edges){ if(!this.road(req,h)) continue; if(a===p) out.add(b); if(b===p) out.add(a); } return [...out].sort(); },
  dist(h,from){ const d={[from]:0}, q=[from]; while(q.length){ const u=q.shift(); for(const v of this.roadsFrom(h,u)) if(v!=='library' && !(v in d)){ d[v]=d[u]+1; q.push(v); } } return d; },
  turn(h){
    h.ledger=[];
    for(const id of [...h.done].sort()) if(this.foremen[id] && !h.lost.has(id)){ h.lost.add(id); h.arrears.add(this.foremen[id]); }
    const say=t=>{ h.ledger.push(t); h.book.push(t); };
    const burn=(p,crew,why)=>{ if(h.burnt.has(p)||!this.fuel[p]) return false; h.burnt.add(p); h.burntBy[p]=crew; say(`${this.crewNames[crew]} burns ${this.placeNames[p]} (${this.fuel[p]}): ${why}`); return true; };
    this.feast(h); this.crises(h);
    const less=(a,b)=>{ for(let i=0;i<a.length;i++) if(a[i]!==b[i]) return a[i]<b[i]; return false; };
    for(let guard=0;guard<40;guard++){
      const jobs=[];
      if(h.phase>=1) for(const p of [...h.arrears].sort()) jobs.push({kind:'arrears',at:[p],p});
      if(h.phase>=2 && !h.roadBurnt) jobs.push({kind:'denial',at:['carr','hedge']});
      if(h.phase>=3) for(const q of this.roadsFrom(h,'library')) if(this.fuel[q]&&!h.burnt.has(q)) jobs.push({kind:'siege',at:[q],p:q});
      let best=null; const crews=Object.keys(h.crews);
      jobs.forEach((j,ji)=>crews.forEach((c,ci)=>{ if(!this.willing(h,c)) return; const d=this.dist(h,h.crews[c]); j.at.forEach((t,ti)=>{ if(!(t in d)) return; const k=[d[t],ji,ci,ti]; if(!best||less(k,best.k)) best={k,j,c,t}; }); }));
      if(!best) break;
      const {j,c,t}=best; h.crews[c]=t;
      if(j.kind==='arrears'){
        const why=`${this.placeNames[j.p]} stopped paying when ${this.foremanAt[j.p]} fell`;
        if(!burn(j.p,c,why)) for(const n of this.roadsFrom(h,j.p)) burn(n,c,why);
        h.arrears.delete(j.p);
      } else if(j.kind==='denial'){ h.roadBurnt=true; say(`${this.crewNames[c]} burns the east hedge road: Tally learned the commons had found its water`); }
      else burn(j.p,c,'it stands at the Library’s gate');
      this.crises(h);
    }
  }
};
export { reach, spine, GS };
