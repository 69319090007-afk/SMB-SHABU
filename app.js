const $ = id => document.getElementById(id);
const money = n => Number(n || 0).toLocaleString("th-TH",{maximumFractionDigits:2})+" บาท";
const sb = window.supabase.createClient(window.SMB_SUPABASE_URL, window.SMB_SUPABASE_KEY);
const today = new Date(); today.setMinutes(today.getMinutes()-today.getTimezoneOffset());
$("bookingDate").min = today.toISOString().slice(0,10);
$("bookingDate").value = today.toISOString().slice(0,10);
let price=299, guests=2, selectedTime="", selectedTable="", opening="11:00", closing="20:00", currentBooking=null, staffUser=null;
const packageIds = {299:null,599:null,999:null};
const statusNames={pending:"รอตรวจสอบมัดจำ",confirmed:"ยืนยันแล้ว",checked_in:"เช็กอินแล้ว",cancelled:"ยกเลิก",no_show:"ไม่มาตามนัด",completed:"เสร็จสิ้น"};
function toast(msg){$("toast").textContent=msg;$("toast").classList.add("show");setTimeout(()=>$("toast").classList.remove("show"),2800)}
function dateStr(){return $("bookingDate").value}
function minutesTime(n){return String(Math.floor(n/60)%24).padStart(2,"0")+":"+String(n%60).padStart(2,"0")}
function startMinutes(t){const [h,m]=t.split(":").map(Number);return h*60+m}
function getTimes(){let out=[];let start=startMinutes(opening),end=startMinutes(closing);for(let t=start;t<=end-120;t+=30)out.push(minutesTime(t));return out}
async function loadPackages(){
 const {data,error}=await sb.from("packages").select("id,name,price").eq("is_active",true).order("price");
 if(error) throw error;
 data.forEach(x=>{packageIds[Number(x.price)]=x.id});
}
async function renderTimes(){
 const el=$("timeSlots");el.innerHTML="";selectedTime="";selectedTable="";
 getTimes().forEach(t=>{const b=document.createElement("button");b.className="slot";b.textContent=t;b.onclick=()=>{selectedTime=t;document.querySelectorAll(".slot").forEach(x=>x.classList.remove("selected"));b.classList.add("selected");renderTables();updateSummary()};el.appendChild(b)});
 if(!el.children.length)el.innerHTML='<p class="empty">ยังไม่มีรอบจอง กรุณาตรวจสอบเวลาเปิด-ปิดร้าน</p>';
 await renderTables();
}
async function renderTables(){
 const el=$("tableGrid");el.innerHTML="";
 let available=[];
 if(selectedTime){
   const {data,error}=await sb.rpc("smb_available_tables",{p_date:dateStr(),p_start:selectedTime});
   if(error){el.innerHTML='<p class="empty">โหลดสถานะโต๊ะไม่สำเร็จ กรุณาลองใหม่</p>';console.error(error);return}
   available=data||[];
 }
 for(let i=1;i<=10;i++){
   const id="T"+String(i).padStart(2,"0"),free=available.includes(id),busy=selectedTime&&!free;
   const b=document.createElement("button");b.className="table-seat"+(busy?" busy":"")+(selectedTable===id?" selected":"");
   b.innerHTML=`<strong>${id}</strong><small>${!selectedTime?"เลือกเวลา":busy?"ไม่ว่าง":"6 ที่นั่ง"}</small>`;
   b.disabled=!selectedTime||busy;
   b.onclick=()=>{selectedTable=id;renderTables();updateSummary()};
   el.appendChild(b);
 }
}
function updateSummary(){
 guests=Math.max(1,Math.min(6,parseInt($("guestCount").value)||1));$("guestCount").value=guests;
 const total=price*guests,dep=total*.5;
 $("sumPackage").textContent="SMB "+(price===299?"CLASSIC":price===599?"PREMIUM":"LUXURY");
 $("sumGuests").textContent=guests+" คน";$("sumTotal").textContent=money(total);$("sumDeposit").textContent=money(dep);$("modalDeposit").textContent=money(dep);
 $("bookingSummary").innerHTML=`<div class="summary-line"><span>วันและเวลา</span><b>${dateStr()||"-"} ${selectedTime||"-"}</b></div><div class="summary-line"><span>โต๊ะ</span><b>${selectedTable||"ยังไม่ได้เลือก"}</b></div><div class="summary-line"><span>ยอดคงเหลือที่ร้าน</span><b>${money(total-dep)}</b></div>`;
}
$("packages").addEventListener("click",e=>{const b=e.target.closest(".package");if(!b)return;document.querySelectorAll(".package").forEach(x=>x.classList.remove("selected"));b.classList.add("selected");price=+b.dataset.price;updateSummary()});
$("guestCount").addEventListener("change",()=>{updateSummary();renderTables()});
$("bookingDate").addEventListener("change",()=>{selectedTable="";renderTables();updateSummary()});
function showPage(p){document.querySelectorAll(".page").forEach(x=>x.classList.remove("active"));$(p+"Page").classList.add("active");document.querySelectorAll(".nav-btn").forEach(x=>x.classList.toggle("active",x.dataset.page===p));if(p==="staff")renderStaff()}
document.querySelectorAll("[data-page]").forEach(b=>b.addEventListener("click",()=>showPage(b.dataset.page)));
$("continuePayment").onclick=()=>{
 const name=$("customerName").value.trim(),phone=$("customerPhone").value.trim();
 if(!selectedTime||!selectedTable)return toast("กรุณาเลือกวัน รอบเวลา และโต๊ะ");
 if(!name)return toast("กรุณากรอกชื่อผู้จอง");
 if(!/^0[0-9]{9}$/.test(phone))return toast("กรุณากรอกเบอร์โทรศัพท์ 10 หลัก");
 if(!packageIds[price])return toast("ไม่พบแพ็กเกจในฐานข้อมูล กรุณาตรวจสอบ Supabase");
 if(!$("agreeTerms").checked)return toast("กรุณายอมรับเงื่อนไขการจอง");
 $("paymentModal").classList.remove("hidden");
};
$("closeModal").onclick=()=>$("paymentModal").classList.add("hidden");
$("submitBooking").onclick=async()=>{
 const btn=$("submitBooking");btn.disabled=true;btn.textContent="กำลังบันทึก...";
 try{
   const {data,error}=await sb.rpc("smb_create_booking",{
     p_name:$("customerName").value.trim(),p_phone:$("customerPhone").value.trim(),
     p_package_id:packageIds[price],p_guest_count:guests,p_date:dateStr(),
     p_start:selectedTime,p_table_id:selectedTable,p_payment_ref:$("paymentRef").value.trim()||null
   });
   if(error)throw error;
   currentBooking=data;
   $("paymentModal").classList.add("hidden");
   $("lookupInput").value=data.reservation_code;
   $("lookupPhone").value=$("customerPhone").value.trim();
   await lookupBooking();
   showPage("status");
   toast("บันทึกการจองแล้ว กรุณารอพนักงานตรวจสอบมัดจำ");
   await renderTables();
 }catch(e){console.error(e);toast(e.message||"บันทึกไม่สำเร็จ กรุณาลองใหม่")}
 finally{btn.disabled=false;btn.textContent="ส่งข้อมูลการจอง"}
};
function reservationHTML(r){
 const start=startMinutes(r.start_at),end=startMinutes(r.end_at);
 return `<div class="reservation-card"><p class="eyebrow">RESERVATION ${r.reservation_code}</p><h3>${r.queue_number} • ${r.table_id}</h3><p><b>${r.customer_name}</b> (${r.phone})</p><p>${r.service_date} เวลา ${r.start_at.slice(0,5)} – ${r.end_at.slice(0,5)} น.</p><p>แพ็กเกจ ${r.package_name} • ${r.guest_count} คน</p><p>ราคาเต็ม ${money(r.total_amount)} • มัดจำ ${money(r.deposit_amount)}</p><p>สถานะ: <b>${statusNames[r.status]||r.status}</b></p><p class="hint">การจองจะยืนยันเมื่อพนักงานตรวจสอบการชำระเงินแล้ว</p></div>`;
}
async function lookupBooking(){
 const code=$("lookupInput").value.trim(),phone=$("lookupPhone").value.trim();
 if(!code||!phone){$("lookupResult").innerHTML='<p class="empty">กรุณากรอกรหัสจองและเบอร์โทรศัพท์</p>';return}
 const {data,error}=await sb.rpc("smb_lookup_booking",{p_code:code,p_phone:phone});
 if(error){console.error(error);$("lookupResult").innerHTML='<p class="empty">ค้นหาไม่สำเร็จ กรุณาลองใหม่</p>';return}
 $("lookupResult").innerHTML=data?reservationHTML(data):'<p class="empty">ไม่พบข้อมูล กรุณาตรวจสอบรหัสจองและเบอร์โทรศัพท์</p>';
}
$("lookupBtn").onclick=lookupBooking;
async function staffCheck(){
 const {data:{user}}=await sb.auth.getUser();
 staffUser=user;
 if(!user){$("staffLogin").classList.remove("hidden");$("staffDashboard").classList.add("hidden");return false}
 const {data,error}=await sb.from("staff_profiles").select("id,role").eq("id",user.id).maybeSingle();
 if(error||!data){await sb.auth.signOut();staffUser=null;toast("บัญชีนี้ยังไม่ได้รับสิทธิ์พนักงาน");return false}
 $("staffLogin").classList.add("hidden");$("staffDashboard").classList.remove("hidden");return true;
}
$("staffLoginBtn").onclick=async()=>{
 const email=$("staffEmail").value.trim(),password=$("staffPassword").value;
 if(!email||!password)return toast("กรุณากรอกอีเมลและรหัสผ่าน");
 const {error}=await sb.auth.signInWithPassword({email,password});
 if(error)return toast("เข้าสู่ระบบไม่สำเร็จ: "+error.message);
 if(await staffCheck()){await renderStaff();toast("เข้าสู่ระบบพนักงานแล้ว")}
};
function statusLabel(s){return statusNames[s]||s}
async function fetchStaffRows(){
 const {data,error}=await sb.from("reservations").select("id,reservation_code,queue_number,guest_count,service_date,start_at,end_at,total_amount,deposit_amount,status,table_id,customers(full_name,phone),packages(name,price),payments(status,amount)").eq("service_date",dateStr()).order("start_at");
 if(error)throw error;
 return (data||[]).map(r=>({...r,customer_name:r.customers?.full_name||"-",phone:r.customers?.phone||"-",package_name:r.packages?.name||"-",price:r.packages?.price||0,payment_status:r.payments?.[0]?.status||"submitted"}));
}
async function renderStaff(){
 if(!$("staffDashboard")||$("staffDashboard").classList.contains("hidden"))return;
 try{
 const rows=await fetchStaffRows();
 $("statsGrid").innerHTML=[["การจองวันนี้",rows.length],["รอตรวจสอบ",rows.filter(r=>r.status==="pending").length],["ยืนยันแล้ว",rows.filter(r=>r.status==="confirmed").length],["ยอดมัดจำรวม",money(rows.filter(r=>["pending","confirmed","checked_in","completed"].includes(r.status)).reduce((a,r)=>a+Number(r.deposit_amount),0))]].map(x=>`<div class="stat"><span>${x[0]}</span><strong>${x[1]}</strong></div>`).join("");
 const tb=$("reservationRows");tb.innerHTML="";
 rows.forEach(r=>{const tr=document.createElement("tr");tr.innerHTML=`<td>${r.queue_number}</td><td>${r.customer_name}<br>${r.phone}</td><td>${r.price}</td><td>${r.guest_count}</td><td>${r.start_at.slice(0,5)}</td><td>${r.table_id}</td><td>${money(r.deposit_amount)}<br><small>${r.payment_status}</small></td><td><span class="status-pill ${r.status}">${statusLabel(r.status)}</span></td><td><button class="action-btn" data-id="${r.id}" data-action="confirm">ยืนยันเงิน</button><button class="action-btn" data-id="${r.id}" data-action="check">เช็กอิน</button><button class="action-btn" data-id="${r.id}" data-action="noshow">No-show</button><button class="action-btn" data-id="${r.id}" data-action="done">เสร็จสิ้น</button></td>`;tb.appendChild(tr)});
 }catch(e){console.error(e);toast("โหลดรายการพนักงานไม่สำเร็จ ตรวจสอบสิทธิ์ฐานข้อมูล")}
}
$("reservationRows").onclick=async e=>{
 const b=e.target.closest("button[data-action]");if(!b)return;
 const map={confirm:"confirmed",check:"checked_in",noshow:"no_show",done:"completed"};
 const status=map[b.dataset.action];
 const {error}=await sb.from("reservations").update({status}).eq("id",b.dataset.id);
 if(error){console.error(error);return toast("อัปเดตไม่สำเร็จ ตรวจสอบสิทธิ์พนักงาน")}
 if(status==="confirmed"){
   const {error:pe}=await sb.from("payments").update({status:"verified",verified_by:staffUser.id,verified_at:new Date().toISOString()}).eq("reservation_id",b.dataset.id);
   if(pe)console.error(pe);
 }
 await renderStaff();await renderTables();toast("อัปเดตสถานะแล้ว");
};
$("saveHours").onclick=()=>{opening=$("openTime").value;closing=$("closeTime").value;if(!opening||!closing||opening>=closing)return toast("กรุณาตรวจสอบเวลาเปิด-ปิด");localStorage.setItem("smbSettings",JSON.stringify({opening,closing}));renderTimes();toast("บันทึกเวลาในอุปกรณ์นี้แล้ว (ยังไม่ซิงก์ข้ามเครื่อง)")};
$("exportCsv").onclick=async()=>{
 try{const rows=await fetchStaffRows();const csv=["คิว,รหัสจอง,ชื่อ,เบอร์โทร,วันที่,เวลา,โต๊ะ,แพ็กเกจ,จำนวนคน,ราคาเต็ม,มัดจำ,สถานะ",...rows.map(r=>[r.queue_number,r.reservation_code,r.customer_name,r.phone,r.service_date,r.start_at,r.table_id,r.package_name,r.guest_count,r.total_amount,r.deposit_amount,r.status].map(v=>'"'+String(v).replaceAll('"','""')+'"').join(","))].join("\n");const blob=new Blob(["\ufeff"+csv],{type:"text/csv;charset=utf-8"}),a=document.createElement("a");a.href=URL.createObjectURL(blob);a.download="SMB-reservations-"+dateStr()+".csv";a.click();URL.revokeObjectURL(a.href)}catch(e){toast("ส่งออกรายงานไม่สำเร็จ")}
};
(async()=>{
 try{
  if(!window.supabase||!window.SMB_SUPABASE_URL||!window.SMB_SUPABASE_KEY)throw new Error("ไม่พบค่าตั้งค่า Supabase");
  await loadPackages();
  await renderTimes();updateSummary();
  await staffCheck();
 }catch(e){console.error(e);toast("เชื่อม Supabase ไม่สำเร็จ: "+e.message)}
})();
