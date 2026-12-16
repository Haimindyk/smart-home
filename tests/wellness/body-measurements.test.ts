import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import {it,expect} from 'vitest';
import {payloadSchemas} from '@/lib/health/model';
it('validates body measurements in the database and on the web',async()=>{
 const db=new PGlite();
 try{
  const sql=readFileSync(new URL('../../supabase/migrations/20261216120000_body_measurements.sql',import.meta.url),'utf8');
  await db.exec(sql.slice(0,sql.indexOf('create table public.body_measurements')));
  const valid=async(d:unknown)=>(await db.query<{v:boolean}>('select public.body_measurement_valid($1::jsonb) v',[JSON.stringify(d)])).rows[0].v;
  const cases:[unknown,boolean][]=[
   [{date:'2026-12-16',waist:84.5},true],
   [{date:'2026-12-16',chest:102,hips:98,neck:38,arm:35,thigh:58,bodyFat:18},true],
   [{date:'2026-12-16'},false],
   [{date:'2026-12-16',waist:5},false],
   [{date:'2026-12-16',bodyFat:80},false],
   [{date:'2026-12-16',shoe:42},false],
   [{date:'2026-12-16',waist:'84'},false],
   [{waist:84},false],
  ];
  for(const [d,ok] of cases){
   expect(await valid(d)).toBe(ok);
   expect(payloadSchemas.body_measurements.safeParse(d).success).toBe(ok);
  }
 }finally{await db.close()}
},30000);
