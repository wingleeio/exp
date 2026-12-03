package js_backend

Runtime_Flag :: enum u8 {
	Defect,
	Int64_Norm,
	Int64_Arith,
	Int64_Div,
	Int64_Wrap,
	Int64_Bit,
	Int64_Inc,
	Int_In,
	Int_Out,
	Map_Boundary,
	Fail_Sync,
	Abort_Sync,
	Option_Unwrap,
	Option_Nested,
	Rec_Open,
	List_Bounds,
	List_Hofs,
	Bytes_Helpers,
	Str_Helpers,
	Fmt_Show,
	Fmt_Spec,
	Eq_Deep,
	Cmp_Deep,
	Vector_Rt,
	Map_Rt,
	Async_Rt,
	Async_Comb_Rt,
	Async_Sem_Rt,
	Async_Chan_Rt,
	Async_Signal_Rt,
	Vclock_Rt,
	Cps_Rt,
	Cps_Ctrl_Rt,
	Async_Cps_Rt,
	Extern_Validate,
	Extern_Rec_Validate,
	Extern_Throws,
	Tco_Mutual,
	Generic_Iter,
}

Runtime_Needs :: bit_set[Runtime_Flag; u64]

@(private = "package")
close_runtime_needs :: proc(raw: Runtime_Needs) -> Runtime_Needs {
	n := raw
	if .Async_Comb_Rt in n || .Async_Chan_Rt in n {
		n += {.Async_Rt, .Option_Nested}
	}
	if .Vclock_Rt in n || .Async_Sem_Rt in n || .Async_Signal_Rt in n {
		n += {.Async_Rt}
	}
	if .Async_Cps_Rt in n {
		n += {.Cps_Rt, .Async_Rt}
	}
	if .Cps_Ctrl_Rt in n {
		n += {.Cps_Rt}
	}
	if .Async_Rt in n {
		n += {.Fail_Sync, .Defect}
	}
	if .List_Hofs in n {
		n += {.Eq_Deep, .Cmp_Deep}
	}
	if .Map_Boundary in n {
		n += {.Map_Rt, .Defect}
	}
	if .Map_Rt in n {
		n += {.Defect, .Cmp_Deep, .Option_Nested}
	}
	if .Vector_Rt in n {
		n += {.Defect, .Option_Nested}
	}
	if .Fmt_Spec in n {
		n += {.Fmt_Show}
	}
	if .Extern_Rec_Validate in n {
		n += {.Extern_Validate}
	}
	if .Int64_Arith in n || .Int64_Div in n || .Int_In in n || .Extern_Validate in n {
		n += {.Defect, .Int64_Norm}
	}
	if .Int64_Wrap in n || .Int64_Bit in n || .Int64_Inc in n || .Str_Helpers in n {
		n += {.Int64_Norm}
	}
	if .Option_Unwrap in n || .List_Bounds in n || .Bytes_Helpers in n {
		n += {.Defect}
	}
	return n
}

@(private = "file")
js_parts :: proc(em: ^Js_Emitter, parts: []string) -> bool {
	for p in parts {
		if !js_str(em, p) {
			return false
		}
	}
	return true
}

@(private = "file")
rt_emit_core_int :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if .Defect in n {
		cnt^ += 1
		if !js_str(em, "const $defect=(k,m)=>{throw{$defect:k,message:m??k};};\n") {
			return false
		}
	}
	if .Int64_Norm in n {
		cnt^ += 1
		if !js_parts(em, []string{
			"const $M=(1n<<53n)-1n,$U=Number,$S=$U($M),$B=BigInt,$I=e=>$B.asIntN(64,e),",
			"$N=v=>typeof v==\"number\",$n64=b=>b>=-$M&&b<=$M?$U(b):b;\n",
		}) {
			return false
		}
	}
	if .Int64_Wrap in n || .Int64_Bit in n {
		if !js_str(em, "const $w64=b=>$n64($I(b));\n") {
			return false
		}
	}
	if .Int64_Arith in n || .Int64_Div in n {
		if !js_str(em, "const $c64=r=>($I(r)!==r&&$defect(\"Int_Overflow\"),$n64(r));\n") {
			return false
		}
	}
	if .Int64_Arith in n {
		cnt^ += 4
		if !js_parts(em, []string{
			"const $add64=(a,b)=>{let r;if($N(a)&&$N(b)&&(r=a+b)>=-$S&&r<=$S)return r;",
			"return $c64($B(a)+$B(b));},",
			"$sub64=(a,b)=>{let r;if($N(a)&&$N(b)&&(r=a-b)>=-$S&&r<=$S)return r;",
			"return $c64($B(a)-$B(b));},",
			"$mul64=(a,b)=>{let r;if($N(a)&&$N(b)&&(r=a*b)>=-$S&&r<=$S)return r||0;",
			"return $c64($B(a)*$B(b));},",
			"$neg64=a=>$N(a)?-a||0:$c64(-a);\n",
		}) {
			return false
		}
	}
	if .Int64_Div in n {
		cnt^ += 2
		if !js_parts(em, []string{
			"const $div64=(a,b)=>{if(b===0||b===0n)$defect(\"Div_By_Zero\");",
			"return $N(a)&&$N(b)?Math.trunc(a/b)||0:$c64($B(a)/$B(b));},",
			"$rem64=(a,b)=>{if(b===0||b===0n)$defect(\"Div_By_Zero\");",
			"if($N(a)&&$N(b))return(a%b)||0;",
			"if(a===-9223372036854775808n&&(b===-1||b===-1n))$defect(\"Int_Overflow\");",
			"return $n64($B(a)%$B(b));};\n",
		}) {
			return false
		}
	}
	return true
}

@(private = "file")
rt_emit_int_extra :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if .Int64_Wrap in n {
		cnt^ += 3
		if !js_parts(em, []string{
			"const $addw64=(a,b)=>$w64($B(a)+$B(b)),$subw64=(a,b)=>$w64($B(a)-$B(b)),",
			"$mulw64=(a,b)=>$w64($B(a)*$B(b));\n",
		}) {
			return false
		}
	}
	if .Int64_Bit in n {
		cnt^ += 7
		if !js_parts(em, []string{
			"const $bnot64=a=>$w64(~$B(a)),$band64=(a,b)=>$w64($B(a)&$B(b)),",
			"$bor64=(a,b)=>$w64($B(a)|$B(b)),$bxor64=(a,b)=>$w64($B(a)^$B(b)),",
			"$shl64=(a,b)=>$w64($B(a)<<($B(b)&63n)),$shr64=(a,b)=>$w64($B(a)>>($B(b)&63n)),",
			"$ushr64=(a,b)=>$w64($B.asUintN(64,$B(a))>>($B(b)&63n));\n",
		}) {
			return false
		}
	}
	if .Int64_Inc in n {
		cnt^ += 1
		if !js_str(em, "const $inc64=x=>$N(x)?(x<$S?x+1:$M+1n):$n64(x+1n);\n") {
			return false
		}
	}
	if .Int_In in n {
		cnt^ += 1
		if !js_parts(em, []string{
			"const $inInt=v=>((typeof v!=\"bigint\"||$I(v)!==v)&&",
			"$defect(\"Extern_Contract\",\"Int\"),$n64(v));\n",
		}) {
			return false
		}
	}
	if .Int_Out in n {
		cnt^ += 1
		if !js_str(em, "const $outInt=$B;\n" if .Int64_Norm in n else "const $outInt=BigInt;\n") {
			return false
		}
	}
	return true
}

@(private = "file")
rt_emit_effects_opt_rec :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if .Fail_Sync in n {
		cnt^ += 1
		if !js_str(em, "const $FAIL=Symbol.for(\"exp.fail.v1\"),$err={k:0,v:void 0},$CANCEL=-1;\n") {
			return false
		}
	}
	if .Abort_Sync in n {
		cnt^ += 1
		if !js_parts(em, []string{
			"const $ABORT=Object.freeze({$abort:1}),$abortSlot={id:0,v:void 0};",
			"let $abortSeq=0;\n",
		}) {
			return false
		}
	}
	if .Tco_Mutual in n {
		cnt^ += 1
		if !js_str(em, "const $TCO=Symbol(),$tb={f:null,a:null};\n") {
			return false
		}
	}
	if .Option_Unwrap in n && !(.Option_Nested in n) {
		cnt^ += 1
		if !js_str(em, "const $uO=o=>(o===void 0&&$defect(\"Unwrap_None\"),o);\n") {
			return false
		}
	}
	if .Option_Nested in n {
		cnt^ += 2
		if !js_parts(em, []string{
			"class $Opt{constructor(d){this.d=d;}}const $O0=new $Opt(0),",
			"$some=v=>v===void 0?$O0:v instanceof $Opt?new $Opt(v.d+1):v,",
			"$val=o=>o instanceof $Opt?o.d?new $Opt(o.d-1):void 0:o;\n",
		}) {
			return false
		}
		if .Option_Unwrap in n {
			cnt^ += 2
			if !js_str(
				em,
				"const $uO=o=>o===void 0?$defect(\"Unwrap_None\"):o,$uN=o=>$val($uO(o));\n",
			) {
				return false
			}
		}
	}
	if .Rec_Open in n {
		cnt^ += 3
		if !js_parts(em, []string{
			"const $rM=(r,k,d,p)=>{const q=k+\"$\";for(const x in r){",
			"const m=x===k?0:x.startsWith(q)?+x.slice(q.length):-1;",
			"if(m<0||d>0||m>0)p.push([m<0?x:m+d?q+(m+d):k,r[x]]);}",
			"return Object.fromEntries(p.sort((a,b)=>a[0]<b[0]?-1:1));},",
			"$rE=(r,k,v)=>$rM(r,k,1,[[k,v]]),$rR=(r,k)=>$rM(r,k,-1,[]),",
			"$rU=(r,u)=>Object.assign({...r},Object.fromEntries(u));\n",
		}) {
			return false
		}
	}
	return true
}

@(private = "file")
rt_emit_list_bytes :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if .List_Bounds in n || .Bytes_Helpers in n || .Vector_Rt in n {
		if !js_parts(em, []string{
			"const $ix=(i,n)=>((typeof i!==\"number\"||i<0||i>=n)&&$defect(\"Index_Bounds\"),i);\n",
		}) {
			return false
		}
	}
	if .List_Bounds in n || .Bytes_Helpers in n || .Vector_Rt in n {
		if !js_parts(em, []string{
			"const $cl=(n,s,e)=>{const l=s<0?0:s>n?n:Number(s);",
			"return[l,e<l?l:e>n?n:Number(e)];};\n",
		}) {
			return false
		}
	}
	if .List_Bounds in n {
		cnt^ += 5
		if !js_parts(em, []string{
			"const $listGet=(a,i)=>a[$ix(i,a.length)],",
			"$listGetOpt=(a,i)=>typeof i===\"number\"&&i>=0&&i<a.length?a[i]:void 0,",
			"$listSet=(a,i,v)=>{const c=a.slice();c[$ix(i,a.length)]=v;return c;},",
			"$listSetMut=(a,i,v)=>(a[$ix(i,a.length)]=v,a),",
			"$listSlice=(a,s,e)=>a.slice(...$cl(a.length,s,e));\n",
		}) {
			return false
		}
		if .Option_Nested in n {
			cnt^ += 1
			if !js_str(
				em,
				"const $listGetOptN=(a,i)=>typeof i===\"number\"&&i>=0&&i<a.length?$some(a[i]):void 0;\n",
			) {
				return false
			}
		}
	}
	if .List_Hofs in n {
		cnt^ += 11
		if !js_parts(em, []string{
			"const $listIndexOf=(a,v)=>{for(let i=0;i<a.length;i++)if($eq(a[i],v))return i;},",
			"$listContains=(a,v)=>$listIndexOf(a,v)!==undefined,",
			"$listMap=(a,f)=>{const r=[];for(let i=0;i<a.length;i++)r.push(f(a[i]));return r;},",
			"$listFilter=(a,f)=>{const r=[];for(const x of a)if(f(x))r.push(x);return r;},",
			"$listFold=(a,v,f)=>{for(const x of a)v=f(v,x);return v;},",
			"$listEach=(a,f)=>{for(const x of a)f(x);},",
			"$listAny=(a,f)=>{for(const x of a)if(f(x))return true;return false;},",
			"$listAll=(a,f)=>{for(const x of a)if(!f(x))return false;return true;},",
			"$listFlatMap=(a,f)=>{const r=[];for(const x of a)for(const y of f(x))r.push(y);return r;},",
			"$listSort=(a,c)=>a.slice().sort(c||$cmp),",
			"$listZip=(a,b)=>{const r=[];for(let i=0;i<a.length&&i<b.length;i++)",
			"r.push({_0:a[i],_1:b[i]});return r;};\n",
		}) {
			return false
		}
	}
	return rt_emit_bytes_helpers(em, n, cnt)
}

@(private = "file")
rt_emit_bytes_helpers :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if !(.Bytes_Helpers in n) {
		return true
	}
	cnt^ += 6
	return js_parts(em, []string{
		"const $bytesNew=x=>Array.isArray(x)?Uint8Array.from(x,v=>Number(v)&255):",
		"new Uint8Array(Number(x||0)),",
		"$bytesGet=(b,i)=>b[$ix(i,b.length)],",
		"$bytesGetOpt=(b,i)=>typeof i===\"number\"&&i>=0&&i<b.length?b[i]:undefined,",
		"$bytesSet=(b,i,v,m)=>{const o=m?b:b.slice();o[$ix(i,b.length)]=Number(v)&255;return o;},",
		"$bytesSlice=(b,s,e)=>b.slice(...$cl(b.length,s,e)),",
		"$bytesConcat=(a,b)=>{const r=new Uint8Array(a.length+b.length);",
		"r.set(a);r.set(b,a.length);return r;};\n",
	})
}

@(private = "file")
rt_emit_fmt_show :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if !(.Fmt_Show in n) {
		return true
	}
	cnt^ += 3
	if !js_parts(em, []string{
		"const $sD=v=>$show(v,1),",
		"$sO=(v,d)=>v===void 0?\"None\":\"Some(\"+(d>1?$sO($val(v),d-1):$sD(d?$val(v):v))+\")\",",
		"$show=(v,q)=>{let t=typeof v,k,j=(a,f=$sD)=>a.map(f).join(\", \");",
		"return t[0]==\"s\"?q?JSON.stringify(v).replace(/\\\\u0000/g,\"\\\\0\"):v:",
		"t[0]==\"n\"?Object.is(v,-0)?\"-0\":\"\"+v:t[0]==\"u\"?\"()\":t[0]==\"f\"?\"<fn>\":",
		"t[0]!=\"o\"||!v?\"\"+v:Array.isArray(v)?\"[\"+j(v)+\"]\":",
		"ArrayBuffer.isView(v)?\"Bytes([\"+v.join(\", \")+\"])\":",
	}) {
		return false
	}
	if .Vector_Rt in n && !js_str(em, "v.$vec?\"Vector([\"+j($vL(v))+\"])\":") {
		return false
	}
	if .Map_Rt in n &&
		!js_str(em, "v.$map?v.n?\"[\"+j($mE(v),e=>$sD(e._0)+\": \"+$sD(e._1))+\"]\":\"[:]\":") {
		return false
	}
	return js_parts(em, []string{
		"(k=Object.keys(v)).length?k.every((x,i)=>x==\"_\"+i)?\"(\"+j(k,x=>$sD(v[x]))+\")\":",
		"\"{ \"+j(k,x=>x+\": \"+$sD(v[x]))+\" }\":\"{}\";};\n",
	})
}

@(private = "file")
rt_emit_fmt_spec :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if !(.Fmt_Spec in n) {
		return true
	}
	cnt^ += 1
	return js_parts(em, []string{
		"const $fmt=(v,p,o)=>{let m=p&&/^([^<>^]?[<>^])?([+\\- ])?(#)?(0)?(\\d+)?",
		"(?:\\.(\\d+))?([xXbBoOeEfFgG?])?$/u.exec(p),O=o&&$sO(v,o-1);",
		"if(!m)return O||$show(v);let[,a=\"\",g,h,z,w,d,t=\"\"]=m,c=t.toLowerCase(),",
		"b={b:2,o:8,x:16}[c],T=typeof v,B=T[1]==\"i\",n=!o&&c!=\"?\"&&(B||T[0]==\"n\"),px=\"\",s,zp=0;",
		"if(n){let ng=v<0||Object.is(v,-0),av=B?ng?-v:v:Math.abs(v),q=+(d??6);zp=B||isFinite(v);",
		"px=(v!=v?\"\":ng?\"-\":g&&g!=\"-\"?g:\"\")+(zp&&b&&h?\"0\"+t:\"\");",
		"s=!zp?\"\"+av:b?BigInt(av).toString(b):c==\"e\"?(+av).toExponential(q):",
		"c==\"f\"||d?(+av).toFixed(q):\"\"+av;zp&&t!=c&&(s=s.toUpperCase());}",
		"else s=O||$show(v,c==\"?\"),d&&(s=[...s].slice(0,+d).join(\"\"));",
		"let P=(w|0)-px.length-[...s].length;if(P>0){if(z&&!a&&zp)return px+\"0\".repeat(P)+s;",
		"let u=[...a],f=u[1]?u[0]:\" \",l=u.at(-1)||(n?\">\":\"<\"),L=l==\">\"?P:l==\"^\"?P>>1:0;",
		"return f.repeat(L)+px+s+f.repeat(P-L);}return px+s;};\n",
	})
}

@(private = "file")
rt_emit_str_fmt :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if .Str_Helpers in n {
		cnt^ += 8
		if !js_parts(em, []string{
			"let $sc0=\"\",$sa0=1,$sl0=0,$sm0=null,$sc1=\"\",$sa1=1,$sl1=0,$sm1=null;\n",
			"const $scInit=s=>{if(s===$sc0)return;if(s===$sc1){let t=$sc0;$sc0=$sc1;$sc1=t;",
			"t=$sa0;$sa0=$sa1;$sa1=t;t=$sl0;$sl0=$sl1;$sl1=t;t=$sm0;$sm0=$sm1;$sm1=t;return;}",
			"const n=s.length;let a=1,l=n,m=null;for(let i=0;i<n;i++){",
			"if((s.charCodeAt(i)&0xFC00)===0xD800){a=0;m=[];for(let j=0;j<n;j++){m.push(j);",
			"if((s.charCodeAt(j)&0xFC00)===0xD800&&j+1<n&&(s.charCodeAt(j+1)&0xFC00)===0xDC00)",
			"j++;}m.push(n);l=m.length-1;break;}}",
			"$sc1=$sc0;$sa1=$sa0;$sl1=$sl0;$sm1=$sm0;$sc0=s;$sa0=a;$sl0=l;$sm0=m;},",
			"$strLenBytes=s=>{const n=s.length;let b=0;for(let i=0;i<n;i++){",
			"const c=s.charCodeAt(i);if(c<128)b++;else if(c<2048)b+=2;",
			"else if((c&0xFC00)===0xD800&&i+1<n&&(s.charCodeAt(i+1)&0xFC00)===0xDC00){b+=4;i++;}",
			"else b+=3;}return b;},",
			"$strLenChars=s=>s.length<2?s.length:($scInit(s),$sl0),",
			"$strIndexOf=(s,u)=>{const i=s.indexOf(u);if(i<0)return;if(!i)return 0;$scInit(s);",
			"if($sa0)return i;let c=0;for(let k=0;k<i;k++){c++;",
			"if((s.charCodeAt(k)&0xFC00)===0xD800&&k+1<i&&(s.charCodeAt(k+1)&0xFC00)===0xDC00)",
			"k++;}return c;},",
			"$strRep=(s,a,b)=>a?s.replaceAll(a,()=>b):s,",
			"$strSlice=(s,a,b)=>{const k=s.length;if(!k)return\"\";",
			"if(k===1)return a<=0&&b>=1?s:\"\";$scInit(s);const n=$sl0,",
			"i=a<0?0:a>n?n:$U(a),j=b<i?i:b>n?n:$U(b);",
			"return j<=i?\"\":$sa0?s.slice(i,j):s.slice($sm0[i],$sm0[j]);},",
			"$strToInt=s=>{if(!/^[+-]?\\d+$/.test(s))return;",
			"const b=$B(s);return $I(b)===b?$n64(b):void 0;},",
			"$strToFloat=s=>{if(!s||/\\s|^[+-]?0[bo]/i.test(s))return;",
			"if(/^[+-]?nan$/i.test(s))return NaN;",
			"if(/^[+-]?inf(inity)?$/i.test(s))return s[0]===\"-\"?-1/0:1/0;",
			"if(/^[+-]0x[0-9a-f]+$/i.test(s))return(s[0]===\"-\"?-1:1)*+s.slice(1);",
			"const v=+s;return Number.isNaN(v)?void 0:v;},",
			"$strTd=typeof TextDecoder!==\"undefined\"?new TextDecoder(\"utf-8\",{fatal:true}):null,",
			"$strFromBytes=b=>{try{return $strTd.decode(b);}catch{}};\n",
		}) {
			return false
		}
	}
	return rt_emit_fmt_show(em, n, cnt) && rt_emit_fmt_spec(em, n, cnt)
}

@(private = "file")
rt_emit_eq_cmp_iter :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if .Eq_Deep in n {
		cnt^ += 1
		if !js_parts(em, []string{
			"const $eq=(a,b)=>{if(a===b)return!0;if(!a||!b||typeof a!=\"object\"||",
			"a.constructor!==b.constructor)return!1;",
			"const K=Object.keys,k=K(a);if(k.length!==K(b).length)return!1;",
			"for(const x of k)if(!(x in b)||!$eq(a[x],b[x]))return!1;return!0;};\n",
		}) {
			return false
		}
	}
	if .Cmp_Deep in n {
		cnt^ += 1
		if !js_parts(em, []string{
			"const $cmp=(a,b)=>{if(a===b)return 0;if(a!==a)return b!==b?0:1;if(b!==b)return-1;",
			"if(!a||!b||typeof a!=\"object\")return a<b?-1:1;",
			"const K=Object.keys,x=K(a),y=K(b);for(let i=0,c;i<x.length&&i<y.length;i++){",
			"if(x[i]!==y[i])return x[i]<y[i]?-1:1;if(c=$cmp(a[x[i]],b[y[i]]))return c;}",
			"return x.length-y.length;};\n",
		}) {
			return false
		}
	}
	if .Generic_Iter in n {
		cnt^ += 1
		if !js_parts(em, []string{
			"function* $iter(c){if(c&&\"inc\" in c){let i=c.start;while(c.inc?i<=c.end:i<c.end){",
			"yield i;i=typeof i===\"number\"&&i<9007199254740991?i+1:BigInt(i)+1n;}}",
			"else yield*(c&&c.$map?$mE(c):c&&c.$vec?$vL(c):c);}\n",
		}) {
			return false
		}
	}
	return true
}

@(private = "file")
rt_emit_vector :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if !(.Vector_Rt in n) {
		return true
	}
	cnt^ += 9
	return js_parts(em, []string{
		"const $vg=(v,i)=>{let n=v.r,s=v.sh;for(;s;s-=5)n=n[(i>>>s)&31];return n[i&31];},",
		"$vs=(n,s,i,x)=>{const c=n.slice(),k=(i>>>s)&31;c[k]=s?$vs(c[k]||[],s-5,i,x):x;return c;},",
		"$vN=()=>({$vec:1,len:0,sh:0,r:[]}),$vG=(v,i)=>$vg(v,$ix(i,v.len)),",
		"$vO=(v,i)=>typeof i==\"number\"&&i>=0&&i<v.len?$some($vg(v,i)):void 0,",
		"$vT=(v,i,x)=>({...v,r:$vs(v.r,v.sh,$ix(i,v.len),x)}),",
		"$vP=(v,x)=>{let s=v.sh,r=v.r;if(v.len>>>s>31)r=[r],s+=5;",
		"return{$vec:1,len:v.len+1,sh:s,r:$vs(r,s,v.len,x)};},",
		"$vX=v=>v.len?{_0:{...v,len:v.len-1},_1:$vg(v,v.len-1)}:void 0,",
		"$vL=v=>Array.from({length:v.len},(_,i)=>$vg(v,i)),",
		"$vF=a=>{let v=$vN();for(const x of a)v=$vP(v,x);return v;},",
		"$vC=(v,s,e)=>$vF($vL(v).slice(...$cl(v.len,s,e)));\n",
	})
}

@(private = "file")
rt_emit_map :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if !(.Map_Rt in n) {
		return true
	}
	cnt^ += 11
	if !js_parts(em, []string{
		"const $mk=t=>t?.l?.h===t?.h?{...t.l,r:{...t,l:t.l.r}}:t,",
		"$mp=t=>t?.r?.r&&t.h===t.r.r.h?{...t.r,h:t.r.h+1,l:{...t,r:t.r.l}}:t,",
		"$mi=(t,k,v,c,a)=>{if(!t)return a.d=1,{k,v,h:1,l:0,r:0};const d=c(k,t.k);",
		"return d?$mp($mk(d<0?{...t,l:$mi(t.l,k,v,c,a)}:{...t,r:$mi(t.r,k,v,c,a)})):{...t,k,v};},",
		"$mf=(m,k)=>{for(let t=m.t,d;t;t=d<0?t.l:t.r)if(!(d=m.c(k,t.k)))return t;},",
		"$mw=(t,m,o=[])=>(t&&($mw(t.l,m,o),o.push(m?m<2?t.v:{_0:t.k,_1:t.v}:t.k),$mw(t.r,m,o)),o),",
		"$mN=c=>({$map:1,c:c||$cmp,n:0,t:0}),",
		"$mS=(m,k,v,a={d:0})=>({...m,t:$mi(m.t,k,v,m.c,a),n:m.n+a.d}),",
		"$mF=(c,p)=>{let m=$mN(c);for(const x of p)m=$mS(m,x[0]??x._0,x[1]??x._1);return m;},",
		"$mG=(m,k)=>($mf(m,k)??$defect(\"Missing_Key\")).v,",
		"$mO=(m,k)=>{const r=$mf(m,k);return r?$some(r.v):void 0;},",
		"$mH=(m,k)=>!!$mf(m,k),$mK=m=>$mw(m.t,0),$mV=m=>$mw(m.t,1),$mE=m=>$mw(m.t,2),",
		"$mM=(a,b)=>{for(const e of $mE(b))a=$mS(a,e._0,e._1);return a;},",
		"$mD=(m,k)=>{let r=$mN(m.c);for(const e of $mE(m))",
		"if(m.c(e._0,k))r=$mS(r,e._0,e._1);return r;};\n",
	}) {
		return false
	}
	if .Map_Boundary in n {
		cnt^ += 2
		return js_parts(em, []string{
			"const $outMap=(m,kf,vf)=>{const r=new Map;for(const e of $mE(m))",
			"r.set(kf?kf(e._0):e._0,vf?vf(e._1):e._1);return r;},",
			"$inMap=(v,kf,vf)=>{if(!(v instanceof Map))$defect(\"Extern_Contract\",\"Map\");",
			"let m=$mN();for(const[k,x]of v)m=$mS(m,kf?kf(k):k,vf?vf(x):x);return m;};\n",
		})
	}
	return true
}

@(private = "file")
rt_emit_async_core :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if !(.Async_Rt in n) {
		return true
	}
	cnt^ += 20
	ab_js := "ab=()=>0,"
	if .Async_Signal_Rt in n {
		ab_js = "ab=(s,x)=>{if(x?.name==\"AbortError\"&&s.x)for(;s;s=s.p)if(s.ac)return 1;},"
	}
	return js_parts(em, []string{
		"{let yc=0;const P=Promise,W=g=>new P(g),F=$FAIL,U=Number,V=void 0,ST=()=>new Set,",
		"mx=v=>(v=U(v))>0?v:0,",
		"mkF=(p,k)=>({scope:{x:!!p?.x,p,k:p?p.k:k,c:ST(),h:ST()},errK:0,st:0,j:ST()}),",
		"onC=(s,g)=>s.x?(g(),()=>0):(s.h.add(g),()=>s.h.delete(g)),",
		"wQ=(f,q,o,v,fn)=>W(r=>{o.f=f;o.r=r;o.x=0;q.add(o);",
		"o.u=onC(f.scope,()=>o.cb&&o.d?o.cb(o):o.x||(o.x=1,q.delete(o),$cF(f),r(v)));fn&&fn();}),",
		"pop=(q,k)=>{for(const w of q){if(!w.x&&!w.f.scope.x)return k||(q.delete(w),w.x=1,w.u()),w;",
		"q.delete(w);}},",
		"wA=q=>{for(const k of[...q])k.x||(k.x=1,k.u(),k.r(V));q.clear();},",
		"fe=(f,k,v)=>(f.errK=k,f.errV=v,F),cn=f=>fe(f,$CANCEL,V),",
		"ex=(f,r)=>r===F&&f.errK&&f.errK!==$CANCEL?{k:f.errK,v:f.errV}:0,",
		"re=(f,e)=>{if(e.k)return fe(f,e.k,e.v);throw e.v;},",
		"fR=(f,c)=>c.st<2?c.res:c.st<3?cn(f):re(f,c.e),",
		"er=(s,e)=>{s.rc!==1&&(s.e||(s.e=e),$cS(s));},", ab_js,
		"dr=async s=>{for(;s.c.size;)for(const c of[...s.c])await c.p;},",
		"tm=(g,m)=>{let t,x=0,f=r=>{if(!x){const d=r>2**31-1?2**31-1:r;",
		"t=setTimeout(()=>r>d?f(r-d):!x&&g(),d);}};f(mx(m));return()=>{x=1;clearTimeout(t);};},",
		"aTm=(f,m)=>$cF(f)?P.resolve(F):W(r=>{let d=0,",
		"c=tm(()=>d||(d=1,u(),r($cF(f)?F:V)),m),",
		"u=onC(f.scope,()=>d||(d=1,c(),$cF(f),r(F)));});",
		"var $rootFiber=k=>mkF(0,k),$cF=f=>f.scope.x&&(cn(f),1),",
		"$ok=(f,r)=>r===F?(f.errK?F:cn(f)):$cF(f)?F:r,",
		"$cS=s=>{if(!s.x){s.x=1;for(const c of[...s.c].reverse())$cS(c.scope);",
		"const h=[...s.h];s.h.clear();for(const g of h)g();}},",
		"$aSp=(f,g,on)=>{const s=f.scope,c=mkF(s),cs=c.scope;s.c.add(c);c.p=(async()=>{",
		"let r,be=0;try{r=$cF(c)?F:await g(c);be=ex(c,r);}catch(x){ab(cs,x)?r=F:be={v:x};}",
		"(be||r===F)&&$cS(cs);be&&er(s,be);cs.c.size&&await dr(cs);const e=be||cs.e;",
		"if(e)c.st=3,c.e=e,er(s,e);else if(r===F||$cF(c))c.st=2,s.rc>1&&(s.cc=1,$cS(s));",
		"else c.st=1,c.res=r;on&&on(c);s.c.delete(c);wA(c.j);cs.h.clear();})();return c;},",
		"$aSc=async(f,g,rc)=>{const p=f.scope,sf=mkF(p),s=sf.scope,u=onC(p,()=>$cS(s));",
		"let r,be=0;s.rc=rc||0;try{r=$cF(sf)?F:await g(sf);be=ex(sf,r);}catch(x){ab(s,x)?r=F:be={v:x};}",
		"(rc===1||be||s.e||p.x||r===F)&&$cS(s);s.c.size&&await dr(s);u();s.h.clear();",
		"const e=be||s.e;return e?re(f,e):r===F||s.cc||$cF(f)?cn(f):r;},",
		"$aJn=async(f,c)=>{if($cF(f))return F;if(!c.st)await wQ(f,c.j,{},0);else await 0;",
		"return $cF(f)?F:fR(f,c);},$aCn=c=>$cS(c.scope),$aSt=c=>c.st,",
		"$aSl=(f,m,k=f.scope.k)=>$cF(f)?F:k?k.sleep(f,U(m)):aTm(f,U(m)),",
		"$aNw=f=>f.scope.k?.now()??Date.now(),",
		"$aYd=async(f,k=f.scope.k)=>$cF(f)?F:k?k.yield(f):",
		"++yc&1023?(await 0,await 0,$cF(f)?F:V):aTm(f,0);",
	})
}

@(private = "file")
rt_emit_async_comb :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if !(.Async_Comb_Rt in n) {
		return true
	}
	cnt^ += 6
	return js_parts(em, []string{
		"var $aPr=(f,x,l,g)=>$aSc(f,async s=>{let n=x.length,i=0,dn=0,o=Array(n);if(!n)return o;",
		"for(let k=Math.min(n,mx(l)||1);k--&&!s.scope.x;)$aSp(s,async c=>{while(i<n){",
		"if($cF(c))return F;const j=i++,r=await g(c,x[j]);if(r===F||$cF(c))return F;o[j]=r;dn++;}});",
		"s.scope.c.size&&await dr(s.scope);return dn<n?F:o;},2),",
		"$aAl=(f,a)=>$aPr(f,a,a.length,(c,g)=>g(c)),",
		"$aAr=async(f,r,o={})=>{const k=Object.keys(r),v=await $aAl(f,k.map(x=>r[x]));",
		"if(v===F||$cF(f))return F;k.map((x,i)=>o[x]=v[i]);return o;},",
		"$aRc=async(f,a)=>{a.length||$defect(\"Panic\");let w=0;",
		"await $aSc(f,async s=>{const sc=s.scope,on=c=>{!w&&c.st&1&&(w=c,$cS(sc));};",
		"for(const g of a){if(sc.x)break;$aSp(s,g,on);}sc.c.size&&await dr(sc);},1);",
		"return $cF(f)||!w?cn(f):fR(f,w);},",
		"$aRt=async(f,n,d,g)=>{d?.call&&(g=d,d=0);",
		"for(let i=0,m=mx(n)||1,dl=mx(d),r;i<m;i++){if($cF(f))return F;r=$ok(f,await g(f));",
		"if(r!==F||f.errK===$CANCEL||i+1>=m||$cF(f))return r;f.errK=f.errV=0;",
		"if(dl&&await $aSl(f,dl)===F)return F;}return cn(f);},",
		"$aTo=async(f,m,g)=>{let to=0,w;const r=await $aSc(f,async s=>{w=$aSp(s,g);",
		"const k=s.scope.k,t=!w.st&&(k?$aSp(s,async c=>{await $aSl(c,m)!==F&&!w.st&&!s.scope.x&&",
		"(to=1,$cS(s.scope));}):tm(()=>!w.st&&!s.scope.x&&(to=1,$cS(s.scope)),m));",
		"await w.p;t&&(k?$cS(t.scope):t());});",
		"if(r===F||$cF(f))return F;return to&&w.st===2?V:w.st===1?$some(w.res):cn(f);};",
	})
}

@(private = "file")
rt_emit_async_prims :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if .Async_Sem_Rt in n {
		cnt^ += 2
		if !js_parts(em, []string{
			"var $sNw=n=>({p:mx(n),q:ST()}),$sHd=async(f,s,g)=>{if($cF(f))return F;",
			"if(s.p>0)s.p--;else if(!await wQ(f,s.q,{},0))return F;",
			"try{return $cF(f)?F:$ok(f,await g(f));}",
			"finally{const w=pop(s.q);w?w.r(1):s.p++;}};",
		}) {
			return false
		}
	}
	if .Async_Chan_Rt in n {
		cnt^ += 8
		if !js_parts(em, []string{
			"const cT=(c,v)=>{const d={v};return c.p.add(d),d;},",
			"cRb=o=>{o.rb||(o.rb=1,o.d.st=2,o.c.rb++,cFl(o.c));},",
			"cGv=(c,d)=>{const k=pop(c.r,1);if(!k)return 0;c.r.delete(k);",
			"d.st===2&&c.rb--;d.st=0;k.d=d;k.r(k);return 1;},",
			"cFl=c=>{for(const d of c.p){d.st===2&&cGv(c,d);break;}",
			"for(let sw;!c.x&&c.b.length+c.p.size<c.m&&(sw=pop(c.w));)c.b.push(sw.v),sw.r(V);",
			"if(!c.p.size&&c.b.length&&pop(c.r,1))cGv(c,cT(c,c.b.shift()));",
			"let sw;if(!c.x&&!c.p.size&&!c.b.length&&pop(c.r,1)&&(sw=pop(c.w)))",
			"cGv(c,cT(c,sw.v)),sw.r(V);c.x&&!c.p.size&&!c.b.length&&wA(c.r);};",
			"var $cNw=m=>({m:m===V?1/0:mx(m),b:[],p:ST(),r:ST(),w:ST(),x:0,rb:0}),",
			"$cSd=(f,c,v)=>$cF(f)?F:c.x?V:pop(c.w,1)?wQ(f,c.w,{v},F):",
			"!c.b.length&&!c.p.size&&pop(c.r,1)?(cGv(c,cT(c,v)),V):",
			"c.b.length+c.p.size<c.m?(c.b.push(v),V):wQ(f,c.w,{v},F),",
			"$cCm=(f,o)=>{if(o===F||o===V)return o===V&&$cF(f)?F:o;o.u();",
			"if(o.rb||$cF(f))return o.rb||cRb(o),cn(f);",
			"o.c.p.delete(o.d);cFl(o.c);return $some(o.d.v);},",
			"$cTk=async(f,c)=>$cF(f)?F:wQ(f,c.r,{c,cb:cRb},F,()=>cFl(c)),",
			"$cCl=c=>{c.x||(c.x=1,wA(c.w),cFl(c));};",
		}) {
			return false
		}
	}
	if .Vclock_Rt in n {
		cnt^ += 1
		if !js_parts(em, []string{
			"var $makeVClock=()=>{let t=0,s=0,a=0;const q=ST(),ts=ST(),",
			"k=()=>{a||(!q.size&&!ts.size)||(a=1,setTimeout(p,0));},",
			"w=e=>{e.x||(e.x=1,e.u(),e.r($cF(e.f)?F:V));},",
			"p=()=>{a=0;if(q.size){const b=[...q];q.clear();for(const e of b)w(e);}else if(ts.size){",
			"let mn=1/0;for(const e of ts)if(e.d<mn)mn=e.d;t=mn;const b=[];",
			"for(const e of ts)if(e.d===mn){ts.delete(e);b.push(e);}",
			"b.sort((x,y)=>x.s-y.s);for(const e of b)w(e);}k();},",
			"en=(f,l,o)=>{const r=wQ(f,l,o,F);return k(),r;};",
			"return{now:()=>t,yield:f=>en(f,q,{f}),",
			"sleep:(f,m)=>en(f,ts,{f,d:t+mx(m),s:++s})};};",
		}) {
			return false
		}
	}
	if .Async_Signal_Rt in n {
		cnt^ += 2
		if !js_parts(em, []string{
			"var $aSg=f=>{const s=f.scope;if(!s.ac){const c=new AbortController;",
			"s.ac=c;onC(s,()=>c.abort());}return s.ac.signal;},",
			"$aOc=(f,g)=>{const s=f.scope;return onC(s,()=>{try{g();}catch(e){er(s,{v:e});}});};",
		}) {
			return false
		}
	}
	if .Async_Rt in n {
		return js_str(em, "}\n")
	}
	return true
}

@(private = "file")
rt_emit_cps :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if .Cps_Rt in n || .Async_Cps_Rt in n {
		cnt^ += 3
		if !js_parts(em, []string{
			"let $cfC=0;const $unwind=(c,b)=>{for(;c&&c!==b;c=c.prev)c.fn&&c.fn();},",
			"$run=(g,c=0)=>{let p=$cfC,s;$cfC=c;try{for(s=g();s?.$t===1;){$cfC=s.cf;s=s.fn();}}",
			"catch(e){$unwind($cfC,0);$cfC=p;throw e;}$cfC=p;return s;};\n",
		}) {
			return false
		}
		if .Fail_Sync in n || .Async_Cps_Rt in n {
			cnt^ += 1
			if !js_parts(em, []string{
				"const $failCps=c=>{for(;c;c=c.prev){$cfC=c.prev;if(c.fn)c.fn();else if(c.fc)return c.fc();}",
				"return $FAIL;};\n",
			}) {
				return false
			}
		}
	}
	if .Cps_Ctrl_Rt in n {
		cnt^ += 2
		if !js_parts(em, []string{
			"{const bC=(d,c,g)=>($cfC=c,d<64?g(d+1):{$t:1,cf:c,fn:()=>g(0)});",
			"var $cH=(p,f)=>(...a)=>{let d=a.pop(),cf=a.pop(),k=a.pop(),hk=p.k,hc=p.cf,u=0;",
			"return bC(d,hc,n=>f(...a,(v,ck,cc,cd)=>{u=1;let pk=p.k,pc=p.cf;",
			"p.k=(rv,_,e)=>(p.k=pk,p.cf=pc,bC(e,cc,m=>ck(rv,cc,m)));p.cf=cc;",
			"return bC(cd,cf,m=>k(v,cf,m));},(rv,_,e)=>(u||$unwind(cf,hc),",
			"bC(e,hc,m=>hk(rv,hc,m))),hc,n));};}\n",
		}) {
			return false
		}
	}
	if .Async_Cps_Rt in n {
		cnt^ += 1
		if !js_parts(em, []string{
			"const $runAsync=async(f,g)=>{let s=$run(g);for(;s?.$t===2;){let c=s.cf,v;",
			"if($cF(f))return $unwind(c,0),$FAIL;try{v=await s.p;}catch(e){$unwind(c,0);throw e;}",
			"if(s.cm)v=s.cm(f,v);if(v===$FAIL){if($cF(f))return $unwind(c,0),$FAIL;",
			"s=$run(()=>$failCps(c),c);if(s===$FAIL)return $FAIL;continue;}",
			"if($cF(f))return $unwind(c,0),$FAIL;s=$run(()=>s.k(v,c,0),c);}return s;};\n",
		}) {
			return false
		}
	}
	return true
}

@(private = "file")
rt_emit_extern :: proc(em: ^Js_Emitter, n: Runtime_Needs, cnt: ^u32) -> bool {
	if .Extern_Validate in n {
		cnt^ += 8
		if !js_parts(em, []string{
			"const $ec=m=>$defect(\"Extern_Contract\",m),$vt=(v,t)=>typeof v===t?v:$ec(t),",
			"$eB=v=>$vt(v,\"boolean\"),$eF=v=>$vt(v,\"number\"),$eS=v=>$vt(v,\"string\"),",
			"$eC=v=>$vt(v,\"function\"),$eY=v=>v instanceof Uint8Array?v:$ec(0),",
			"$eO=v=>v&&typeof v==\"object\"?v:$ec(0),",
			"$eI=v=>$N(v)&&Number.isSafeInteger(v)?v||0:typeof v==\"bigint\"&&$I(v)===v?$n64(v):$ec(0),",
			"$eA=(v,e)=>Array.isArray(v)?v.map(e):$ec(0);\n",
		}) {
			return false
		}
	}
	if .Extern_Rec_Validate in n {
		cnt^ += 1
		if !js_parts(em, []string{
			"const $eR=(r,v,O=Object,p=O.getPrototypeOf(r))=>!p||p===O.prototype?v:",
			"O.keys(v).every(k=>O.is(r[k],v[k]))?r:",
			"O.create(p,O.assign(O.create(null),O.getOwnPropertyDescriptors(r),",
			"O.getOwnPropertyDescriptors(v)));\n",
		}) {
			return false
		}
	}
	if .Extern_Throws in n {
		cnt^ += 2
		if !js_parts(em, []string{
			"const $exM=e=>e&&typeof e===\"object\"&&typeof e.message===\"string\"",
			"?e.message:String(e),",
			"$exC=e=>e&&typeof e===\"object\"&&typeof e.code===\"string\"?e.code:\"\";\n",
		}) {
			return false
		}
	}
	return true
}

@(private = "package")
emit_runtime_helpers :: proc(em: ^Js_Emitter) -> (u32, u32, bool) {
	if em.needs == {} {
		return 0, 0, true
	}
	closed := close_runtime_needs(em.needs)
	em.needs = closed
	start_bytes := em.js_out.len_bytes
	helper_count: u32 = 0
	ok := rt_emit_core_int(em, closed, &helper_count)
	ok = ok && rt_emit_int_extra(em, closed, &helper_count)
	ok = ok && rt_emit_effects_opt_rec(em, closed, &helper_count)
	ok = ok && rt_emit_list_bytes(em, closed, &helper_count)
	ok = ok && rt_emit_str_fmt(em, closed, &helper_count)
	ok = ok && rt_emit_eq_cmp_iter(em, closed, &helper_count)
	ok = ok && rt_emit_vector(em, closed, &helper_count)
	ok = ok && rt_emit_map(em, closed, &helper_count)
	ok = ok && rt_emit_async_core(em, closed, &helper_count)
	ok = ok && rt_emit_async_comb(em, closed, &helper_count)
	ok = ok && rt_emit_async_prims(em, closed, &helper_count)
	ok = ok && rt_emit_cps(em, closed, &helper_count)
	ok = ok && rt_emit_extern(em, closed, &helper_count)
	if !ok {
		return 0, 0, false
	}
	end_bytes := em.js_out.len_bytes
	assert(end_bytes >= start_bytes)
	return helper_count, end_bytes - start_bytes, true
}
