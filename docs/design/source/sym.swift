import AppKit
import SwiftUI
// stdin: {"names":[...],"size":N}  -> {"name":{"paths":[{"d":..,"opacity":1}]}}
final class Ctx { var a:CGFloat=1; var d=""; var ctm=CGAffineTransform.identity; var stack:[CGAffineTransform]=[]; var paths:[[String:Any]]=[]; let h:CGFloat; init(_ h:CGFloat){self.h=h}
 func p(_ x:CGFloat,_ y:CGFloat)->String{ let q=CGPoint(x:x,y:y).applying(ctm); return String(format:"%.3f %.3f",q.x,h-q.y)} }
func nums(_ s:CGPDFScannerRef,_ n:Int)->[CGFloat]{ var r=[CGFloat](); for _ in 0..<n{ var v:CGPDFReal=0; if CGPDFScannerPopNumber(s,&v){r.insert(v,at:0)} else {r.insert(0,at:0)} }; return r }
func c(_ i:UnsafeMutableRawPointer?)->Ctx{ Unmanaged<Ctx>.fromOpaque(i!).takeUnretainedValue() }
func outline(_ name:String,_ size:CGFloat)->[String:Any]?{
 guard NSImage(systemSymbolName:name,accessibilityDescription:nil) != nil else {return nil}
 let data=NSMutableData(); var box=CGRect(x:0,y:0,width:size,height:size)
 let g=CGContext(consumer:CGDataConsumer(data:data)!,mediaBox:&box,nil)!
 MainActor.assumeIsolated {
  let im=Image(systemName:name).font(.system(size:size*0.82))
  let r=ImageRenderer(content:AnyView(name.hasSuffix(".circle.fill") ? AnyView(im.symbolRenderingMode(.palette).foregroundStyle(.white,.black).fixedSize()) : AnyView(im.foregroundStyle(.black).fixedSize())))
  r.render { sz, draw in let k=min(1,size/max(sz.width,sz.height)); g.beginPDFPage(nil); g.translateBy(x:(size-sz.width*k)/2,y:(size-sz.height*k)/2); g.scaleBy(x:k,y:k); draw(g); g.endPDFPage() }
 }
 g.closePDF()
 let doc=CGPDFDocument(CGDataProvider(data:data)!)!; let page=doc.page(at:1)!
 let t=CGPDFOperatorTableCreate()!
 CGPDFOperatorTableSetCallback(t,"q"){_,i in let x=c(i);x.stack.append(x.ctm)}
 CGPDFOperatorTableSetCallback(t,"Q"){_,i in let x=c(i);if let l=x.stack.popLast(){x.ctm=l}}
 CGPDFOperatorTableSetCallback(t,"cm"){s,i in let x=c(i);let n=nums(s,6);x.ctm=CGAffineTransform(a:n[0],b:n[1],c:n[2],d:n[3],tx:n[4],ty:n[5]).concatenating(x.ctm)}
 CGPDFOperatorTableSetCallback(t,"m"){s,i in let x=c(i);let n=nums(s,2);x.d+="M"+x.p(n[0],n[1])}
 CGPDFOperatorTableSetCallback(t,"l"){s,i in let x=c(i);let n=nums(s,2);x.d+="L"+x.p(n[0],n[1])}
 CGPDFOperatorTableSetCallback(t,"c"){s,i in let x=c(i);let n=nums(s,6);x.d+="C"+x.p(n[0],n[1])+" "+x.p(n[2],n[3])+" "+x.p(n[4],n[5])}
 CGPDFOperatorTableSetCallback(t,"h"){_,i in c(i).d+="Z"}
 CGPDFOperatorTableSetCallback(t,"re"){s,i in let x=c(i);let n=nums(s,4);x.d+="M"+x.p(n[0],n[1])+"L"+x.p(n[0]+n[2],n[1])+"L"+x.p(n[0]+n[2],n[1]+n[3])+"L"+x.p(n[0],n[1]+n[3])+"Z"}
 for op in ["f","F","b","B"]{ CGPDFOperatorTableSetCallback(t,op){_,i in let x=c(i);if !x.d.isEmpty{x.paths.append(["d":x.d,"opacity":x.a,"rule":"NONZERO"])};x.d=""} }
 CGPDFOperatorTableSetCallback(t,"f*"){_,i in let x=c(i);if !x.d.isEmpty{x.paths.append(["d":x.d,"opacity":x.a,"rule":"EVENODD"])};x.d=""}
 CGPDFOperatorTableSetCallback(t,"gs"){s,i in var nm:UnsafePointer<Int8>?; guard CGPDFScannerPopName(s,&nm),let nm,let o=CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s),"ExtGState",nm) else{return}; var d:CGPDFDictionaryRef?; guard CGPDFObjectGetValue(o,.dictionary,&d),let d else{return}; var v:CGPDFReal=1; if CGPDFDictionaryGetNumber(d,"ca",&v){c(i).a=v} }
 CGPDFOperatorTableSetCallback(t,"n"){_,i in c(i).d=""}
 CGPDFOperatorTableSetCallback(t,"Do"){s,i in var nm:UnsafePointer<Int8>?; guard CGPDFScannerPopName(s,&nm),let nm else{return}; let cs=CGPDFScannerGetContentStream(s); guard let o=CGPDFContentStreamGetResource(cs,"XObject",nm) else{return}; var st:CGPDFStreamRef?; guard CGPDFObjectGetValue(o,.stream,&st),let st else{return}; let x=c(i); x.stack.append(x.ctm); let dict=CGPDFStreamGetDictionary(st)!; var res:CGPDFDictionaryRef?; CGPDFDictionaryGetDictionary(dict,"Resources",&res); let inner=CGPDFContentStreamCreateWithStream(st,res ?? dict,cs); let sc=CGPDFScannerCreate(inner,tbl!,i); CGPDFScannerScan(sc); if let l=x.stack.popLast(){x.ctm=l} }
 tbl=t
 let x=Ctx(size); let cs=CGPDFContentStreamCreateWithPage(page); let sc=CGPDFScannerCreate(cs,t,Unmanaged.passUnretained(x).toOpaque()); CGPDFScannerScan(sc)
 if name.hasSuffix(".circle.fill"), x.paths.count>1 { return ["paths":[["d":x.paths.map{$0["d"] as! String}.joined(),"opacity":1,"rule":"EVENODD"]]] }
 return ["paths":x.paths]
}
var tbl:CGPDFOperatorTableRef?
let q=try! JSONSerialization.jsonObject(with:FileHandle.standardInput.readDataToEndOfFile()) as! [String:Any]
var out=[String:Any](); for n in q["names"] as! [String]{ if let r=outline(n,CGFloat(truncating:q["size"] as! NSNumber)){out[n]=r} }
print(String(data:try! JSONSerialization.data(withJSONObject:out),encoding:.utf8)!)
