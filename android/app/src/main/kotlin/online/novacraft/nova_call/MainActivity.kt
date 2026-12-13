package online.novacraft.nova_call

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.provider.CallLog.Calls
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity(){
 private var pending:MethodChannel.Result?=null
 private var payload:String?=null
 override fun configureFlutterEngine(engine:FlutterEngine){
  super.configureFlutterEngine(engine)
  MethodChannel(engine.dartExecutor.binaryMessenger,"nova/device").setMethodCallHandler { c,r ->
   if(pending!=null){r.error("busy","Finish the previous action",null);return@setMethodCallHandler}
   try {
    when(c.method){
     "dir" -> r.success(filesDir.absolutePath)
     "dial" -> { startActivity(Intent(Intent.ACTION_DIAL,Uri.fromParts("tel",c.arguments as String,null)));r.success(true) }
     "applyEdit" -> {
      val args=c.arguments as List<*>
      val before=args[0] as List<*>
      val after=args[1] as List<*>
      pending=r
      editRequest=Pair(before,after)
      if(checkSelfPermission(Manifest.permission.WRITE_CALL_LOG)==PackageManager.PERMISSION_GRANTED) applyEdit()
      else requestPermissions(arrayOf(Manifest.permission.WRITE_CALL_LOG),906)
     }
     "import" -> {
      pending=r
      if(checkSelfPermission(Manifest.permission.READ_CALL_LOG)==PackageManager.PERMISSION_GRANTED) readLogs()
      else requestPermissions(arrayOf(Manifest.permission.READ_CALL_LOG),904)
     }
     "save","open" -> {
      pending=r
      payload=c.arguments as String?
      val intent=if(payload==null) Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*") else Intent(Intent.ACTION_CREATE_DOCUMENT).setType("application/octet-stream").putExtra(Intent.EXTRA_TITLE,"NovaCall-"+System.currentTimeMillis()+".nova")
      startActivityForResult(intent.addCategory(Intent.CATEGORY_OPENABLE),905)
     }
     else -> r.notImplemented()
    }
   }catch(e:Exception){pending=null;payload=null;editRequest=null;r.error("device","Action unavailable on this device",null)}
  }
 }
 private fun finishAction(value:Any?,error:String?=null){
  val r=pending;pending=null;payload=null;editRequest=null
  if(error==null)r?.success(value) else r?.error("device",error,null)
 }
 override fun onRequestPermissionsResult(code:Int,p:Array<out String>,g:IntArray){
  super.onRequestPermissionsResult(code,p,g)
  if(code==906 && pending!=null){
   if(g.firstOrNull()==PackageManager.PERMISSION_GRANTED)applyEdit()
   else finishAction(null,"Write access denied or restricted by Android. No edit made.")
  }
  if(code==904 && pending!=null){
   if(g.firstOrNull()==PackageManager.PERMISSION_GRANTED)readLogs()
   else finishAction(null,"Call history access denied or restricted. Manual entries remain available.")
  }
 }
 private var editRequest:Pair<List<*>,List<*>>?=null
 private fun applyEdit(){
  val (old,new)=editRequest ?: return finishAction(null,"Select the call again")
  Thread{
   try{
    val types=intArrayOf(1,2,3,5)
    val phone=new[0] as String
    val date=(new[1] as Number).toLong()
    val seconds=(new[2] as Number).toLong()
    val type=types[new[3] as Int]
    val id=old[5].toString()
    require(old[6]==Calls.PRESENTATION_ALLOWED && phone.isNotBlank() && date>=0 && seconds>=0)
    val values=android.content.ContentValues().apply{
     if(phone!=old[0]){
      put(Calls.NUMBER,phone)
      putNull(Calls.CACHED_NAME)
      putNull(Calls.CACHED_NORMALIZED_NUMBER)
      putNull(Calls.CACHED_FORMATTED_NUMBER)
      putNull(Calls.CACHED_LOOKUP_URI)
      putNull(Calls.CACHED_PHOTO_ID)
      putNull(Calls.CACHED_PHOTO_URI)
     }
     put(Calls.DATE,date);put(Calls.DURATION,seconds);put(Calls.TYPE,type)
    }
    val cols=arrayOf(Calls._ID,Calls.NUMBER,Calls.DATE,Calls.DURATION,Calls.TYPE,Calls.NUMBER_PRESENTATION)
    val where=cols.joinToString(" AND "){it+"=?"}
    val expected=arrayOf(id,old[0].toString(),old[2].toString(),old[3].toString(),types[old[4] as Int].toString(),Calls.PRESENTATION_ALLOWED.toString())
    val count=contentResolver.update(Calls.CONTENT_URI,values,where,expected)
    val ok=count==1 && contentResolver.query(Calls.CONTENT_URI,cols,Calls._ID+"=?",arrayOf(id),null)?.use{
      it.moveToFirst() && it.getString(1)==phone && it.getLong(2)==date && it.getLong(3)==seconds && it.getInt(4)==type
    }==true
    runOnUiThread{
     if(ok) finishAction(true)
     else finishAction(null,if(count==0)"Call changed or unavailable. Refresh before retrying." else "Unable to verify. Check the Phone app.")
    }
   } catch(e:Exception){runOnUiThread{finishAction(null,"Android blocked the edit or verification failed. Check the Phone app.")}}
  }.start()
 }
 private fun readLogs(){
  Thread{
   try{
    val rows=mutableListOf<List<Any>>()
    val fields=arrayOf(Calls.NUMBER,Calls.CACHED_NAME,Calls.DATE,Calls.DURATION,Calls.TYPE,Calls._ID,Calls.NUMBER_PRESENTATION)
    val cursor=contentResolver.query(Calls.CONTENT_URI,fields,null,null,Calls.DATE+" DESC") ?: error("Unavailable")
    cursor.use{
     while(rows.size<1000 && it.moveToNext()){
      val kind=when(it.getInt(4)){1->0;2->1;3->2;5->3;else->continue}
      rows.add(listOf(it.getString(0)?:"",it.getString(1)?:"",it.getLong(2),it.getLong(3),kind,it.getLong(5),it.getInt(6)))
     }
    }
    runOnUiThread{finishAction(rows)}
   } catch(e:Exception){runOnUiThread{finishAction(null,"Could not read call history. Check phone permissions.")}}
  }.start()
 }
 override fun onActivityResult(code:Int,result:Int,data:Intent?){
  super.onActivityResult(code,result,data)
  if(code!=905||pending==null)return
  val uri=data?.data
  if(result!=RESULT_OK||uri==null){finishAction(null);return}
  val bytes=payload
  Thread{
   try{
    val value:Any=if(bytes!=null){
     requireNotNull(contentResolver.openOutputStream(uri)).use{it.write(bytes.toByteArray())};true
    }else{
     requireNotNull(contentResolver.openInputStream(uri)).bufferedReader().use{
      val buf=CharArray(8192);val s=StringBuilder()
      while(true){val n=it.read(buf);if(n<0)break;require(s.length+n<=8000000);s.append(buf,0,n)}
      s.toString()
     }
    }
    runOnUiThread{finishAction(value)}
   }catch(e:Exception){runOnUiThread{finishAction(null,"File unavailable or over 8 MB")}}
  }.start()
 }
}
