import { useEffect, useRef, useState } from 'react';
import JsBarcode from 'jsbarcode';
import { jsPDF } from 'jspdf';
import { Printer, ScanBarcode } from 'lucide-react';
import { Button } from './ui/button';
import { Input } from './ui/input';
import { Dialog, DialogContent, DialogTitle, DialogDescription } from './ui/dialog';
import { labelFormats, labelPages, stickerValue, initialLabelCopies, defaultLabelCopies, type LabelFormat, type LabelProduct } from '@/lib/barcode-labels';

function Barcode({value,onReady}:{value:string;onReady?:(ok:boolean)=>void}) {
  const ref=useRef<SVGSVGElement>(null);
  const [error,setError]=useState(false);
  useEffect(()=>{if(!ref.current)return;try{JsBarcode(ref.current,value,{format:'CODE128',displayValue:false,height:38,width:1.5,margin:10});setError(false);onReady?.(true);}catch{setError(true);onReady?.(false);}},[value,onReady]);
  return <>{error&&<p className="text-xs text-destructive">Code cannot be printed</p>}<svg ref={ref} aria-label={`Barcode ${value}`} className="sticker-barcode"/></>;
}
const stickerMoney = new Intl.NumberFormat('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
function Sticker({product}:{product:LabelProduct}) {
  return <div className="barcode-sticker"><p className="sticker-name">{product.name}</p><Barcode value={stickerValue(product)}/><div className="sticker-meta">{product.modelCode&&<span className="sticker-meta-line"><strong>Model:</strong> {product.modelCode}</span>}<span className="sticker-meta-line"><strong>SKU:</strong> {product.sku}</span></div><div className="sticker-price-row">{Number(product.mrp)>0&&<span className="sticker-mrp">MRP: <s>{'NPR '+stickerMoney.format(Number(product.mrp))}</s></span>}<strong className="sticker-selling-price">NPR {stickerMoney.format(product.price)}</strong></div></div>;
}

function fitPdfText(doc:jsPDF,text:string,maxWidth:number,fontSize:number,minFontSize=4) {
  let size=fontSize;
  doc.setFontSize(size);
  while(doc.getTextWidth(text)>maxWidth && size>minFontSize){
    size=Math.max(minFontSize,size-0.25);
    doc.setFontSize(size);
  }
  if(doc.getTextWidth(text)>maxWidth){
    const suffix='…';
    let shortened=text;
    while(shortened.length>1 && doc.getTextWidth(shortened+suffix)>maxWidth) shortened=shortened.slice(0,-1);
    text=shortened.length<text.length?shortened+suffix:shortened;
  }
  return text;
}

function buildBarcodePdf(pages:(LabelProduct|null)[][],format:LabelFormat) {
  const f=labelFormats[format];
  const doc=new jsPDF({orientation:'portrait',unit:'mm',format:[f.pageWidth,f.pageHeight],compress:true});
  const drawLabel=(product:LabelProduct,x:number,y:number,rowIndex:number)=>{
    const inset=2;
    const barcodeCanvas=document.createElement('canvas');
    JsBarcode(barcodeCanvas,stickerValue(product),{format:'CODE128',displayValue:false,height:90,width:2,margin:0,background:'#FFF9F0'});
    // Premium Auraluxe sticker stock: warm ivory, champagne keyline and charcoal copy.
    doc.setFillColor(255,249,240);
    doc.rect(x,y,f.width,f.height,'F');
    doc.setDrawColor(183,165,138);
    doc.setLineWidth(0.25);
    doc.rect(x+0.55,y+0.55,f.width-1.1,f.height-1.1,'S');
    // Keep the approved VCR label geometry; only position text within the existing sticker.
    const baseBarcodeHeight=Math.min(10.5,Math.max(6.5,f.height*0.34));
    // Preserve the barcode's native aspect ratio: scale it down as a unit rather
    // than stretching bars to fill a fixed-width/fixed-height box.
    const barcodeAspect=barcodeCanvas.width/barcodeCanvas.height;
    const maxBarcodeWidth=f.width-inset*2;
    const fittedBaseBarcodeHeight=Math.min(baseBarcodeHeight,maxBarcodeWidth/barcodeAspect);
    // VCR 40/48-up sheets reach the physical page edges. Reserve printer-safe
    // top/bottom bands for the edge rows, then fit the barcode into the remaining
    // vertical space so its metadata never collides with the selling-price chip.
    const edgeFormat=format==='a4-40'||format==='a4-48';
    // Keep the already-correct middle rows untouched. Add small, format-aware
    // safety offsets only to the rows identified in the user's printed sheet.
    const topRowOffset=edgeFormat&&rowIndex===0?4.4:edgeFormat&&rowIndex<=2?1.4:0;
    const bottomRowOffset=edgeFormat&&rowIndex===f.rows-1?4:edgeFormat&&rowIndex>=f.rows-3?1.4:0;
    const priceY=y+f.height-4.3-bottomRowOffset;
    const priceChipTop=priceY-3.15;
    const barcodeY=y+4.2+topRowOffset;
    const verticalBarcodeSpace=Math.max(3.5,priceChipTop-barcodeY-2.8);
    const barcodeHeight=Math.min(fittedBaseBarcodeHeight,verticalBarcodeSpace);
    const finalBarcodeWidth=barcodeHeight*barcodeAspect;
    const finalBarcodeX=x+(f.width-finalBarcodeWidth)/2;
    const nameFont=f.width<55?7.5:8.2;
    doc.setTextColor(23,23,23);
    doc.setFont('helvetica','bold');
    const name=fitPdfText(doc,product.name,f.width-inset*2,nameFont,4.5);
    // Keep the first-row product title below the printer's top unprintable band.
    // Barcode and metadata move with it as one content group to preserve spacing.
    doc.text(name,x+f.width/2,y+3.7+topRowOffset,{align:'center'});
    doc.addImage(barcodeCanvas.toDataURL('image/png'),'PNG',finalBarcodeX,barcodeY,finalBarcodeWidth,barcodeHeight,undefined,'FAST');

    // Place the model/SKU line directly below the barcode and anchor the price row
    // to the bottom of each physical sticker so it cannot drift beyond short 48-up labels.
    const barcodeBottom=barcodeY+barcodeHeight;
    const metaY=barcodeBottom+1.8;
    doc.setFont('helvetica','normal');
    const metaText=product.modelCode? `Model: ${product.modelCode}   SKU: ${product.sku}` : `SKU: ${product.sku}`;
    doc.setFontSize(6.2);
    doc.text(fitPdfText(doc,metaText,f.width-inset*2,6.2,4.5),x+f.width/2,metaY,{align:'center'});

    const mrpValue=Number(product.mrp);
    const mrpText=Number.isFinite(mrpValue)&&mrpValue>0? `MRP ${stickerMoney.format(mrpValue)}` : '';
    const sellingValue=Number(product.price);
    const sellingText=`NPR ${stickerMoney.format(Number.isFinite(sellingValue)?sellingValue:0)}`;
    const availablePriceWidth=f.width-inset*2;
    let mrpFontSize=6.2;
    let sellingFontSize=8.8;
    const gap=mrpText?1.2:0;
    const chipPadding=1.8;
    const chipHeight=4.5;
    // Lift only the final row's price block clear of the printer's bottom non-printable area.
    // Shared priceY above keeps the price block inside the page-edge printable band.
    doc.setFont('helvetica','normal');
    doc.setFontSize(mrpFontSize);
    let mrpWidth=mrpText?doc.getTextWidth(mrpText):0;
    doc.setFont('helvetica','bold');
    doc.setFontSize(sellingFontSize);
    let sellingWidth=doc.getTextWidth(sellingText);

    // Scale both values together when necessary; never let either price leave the sticker.
    while(mrpWidth+gap+sellingWidth+chipPadding>availablePriceWidth && (mrpFontSize>4.2 || sellingFontSize>5.2)){
      mrpFontSize=Math.max(4.2,mrpFontSize-0.2);
      sellingFontSize=Math.max(5.2,sellingFontSize-0.2);
      doc.setFont('helvetica','normal');doc.setFontSize(mrpFontSize);mrpWidth=mrpText?doc.getTextWidth(mrpText):0;
      doc.setFont('helvetica','bold');doc.setFontSize(sellingFontSize);sellingWidth=doc.getTextWidth(sellingText);
    }
    const mrpMaxWidth=Math.max(0,availablePriceWidth-sellingWidth-gap-chipPadding);
    const safeMrpText=mrpText?fitPdfText(doc,mrpText,mrpMaxWidth,mrpFontSize,3.8):'';
    doc.setFont('helvetica','normal');doc.setFontSize(mrpFontSize);
    mrpWidth=safeMrpText?doc.getTextWidth(safeMrpText):0;
    doc.setFont('helvetica','bold');doc.setFontSize(sellingFontSize);
    sellingWidth=doc.getTextWidth(sellingText);
    const safeSellingText=fitPdfText(doc,sellingText,Math.max(4,availablePriceWidth-mrpWidth-gap-chipPadding),sellingFontSize,4.8);
    doc.setFont('helvetica','bold');doc.setFontSize(sellingFontSize);
    sellingWidth=doc.getTextWidth(safeSellingText);
    const totalWidth=mrpWidth+gap+sellingWidth+chipPadding;
    const priceStart=x+(f.width-totalWidth)/2;

    if(safeMrpText){
      doc.setFont('helvetica','normal');
      doc.setFontSize(mrpFontSize);
      doc.setTextColor(85,85,85);
      doc.text(safeMrpText,priceStart,priceY);
      doc.setLineWidth(0.18);
      doc.setDrawColor(85,85,85);
      doc.line(priceStart,priceY-0.65,priceStart+mrpWidth,priceY-0.65);
    }
    const chipX=priceStart+mrpWidth+gap;
    doc.setFillColor(112,31,53);
    doc.roundedRect(chipX,priceY-3.15,sellingWidth+chipPadding,chipHeight,0.8,0.8,'F');
    doc.setFont('helvetica','bold');
    doc.setFontSize(sellingFontSize);
    doc.setTextColor(255,255,255);
    doc.text(safeSellingText,chipX+chipPadding/2,priceY-0.1);
  };
  pages.forEach((page,pageIndex)=>{
    if(pageIndex>0)doc.addPage([f.pageWidth,f.pageHeight],'portrait');
    page.forEach((product,slot)=>{
      if(!product)return;
      const column=slot%f.columns;
      const row=Math.floor(slot/f.columns);
      const x=f.left+column*(f.width+f.gap);
      const y=f.top+row*f.height;
      drawLabel(product,x,y,row);
    });
  });
  return doc;
}

export function BarcodeStickers({products, autoOpen=false}:{products:LabelProduct[];autoOpen?:boolean}) {
  const [open,setOpen]=useState(false),[search,setSearch]=useState(''),[copies,setCopies]=useState<Record<string,number>>({});
  const [format,setFormat]=useState<LabelFormat>('a4-40'),[start,setStart]=useState(1);
  const [printing,setPrinting]=useState(false),[error,setError]=useState('');
  const showDialog=()=>{setCopies(initialLabelCopies(products));setOpen(true);setError('');};
  useEffect(()=>{if(autoOpen&&products.length){setCopies(initialLabelCopies(products));setOpen(true);}},[autoOpen,products.length]);
  const filteredProducts=products.filter(p=>`${p.name} ${p.sku} ${p.modelCode??''}`.toLowerCase().includes(search.toLowerCase()));
  const selected=products.filter(p=>(copies[p.id]??0)>0);
  const selectVisible=()=>setCopies(current=>({...current,...Object.fromEntries(filteredProducts.map(p=>[p.id,Math.max(1,defaultLabelCopies(p.stock))]))}));
  const unselectVisible=()=>setCopies(current=>({...current,...Object.fromEntries(filteredProducts.map(p=>[p.id,0]))}));
  let pages:(LabelProduct|null)[][]=[];let validation='';
  try{pages=labelPages(selected.map(product=>({product,copies:copies[product.id]??0})),format,start);}catch(e){validation=e instanceof Error?e.message:'Check label quantities.';}
  const f=labelFormats[format];
  const invalid=selected.some(p=>!/^[\x20-\x7E]+$/.test(stickerValue(p)));
  const handlePrint=()=>{
    setError('');
    const popup=window.open('about:blank','_blank');
    if(!popup){setError('Allow pop-ups for BizSathi to open the print-ready PDF.');return;}
    try{
      const doc=buildBarcodePdf(pages,format);
      doc.setProperties({title:'BizSathi Barcode Labels',subject:`${selected.length} selected SKUs`});
      doc.autoPrint();
      const url=URL.createObjectURL(doc.output('blob'));
      popup.location.replace(url);
      setPrinting(true);
      window.setTimeout(()=>setPrinting(false),1200);
    }catch(e){
      popup.close();
      setError(e instanceof Error?e.message:'Unable to generate the barcode PDF.');
    }
  };
  return <><Button variant="outline" disabled={!products.length} onClick={showDialog}><ScanBarcode/>Print barcode labels</Button>
    <Dialog open={open} onOpenChange={setOpen}><DialogContent className="barcode-sticker-dialog max-h-[90dvh] w-[calc(100%-2rem)] max-w-4xl overflow-y-auto"><DialogTitle>Barcode sticker sheets</DialogTitle><DialogDescription>{selected.length} SKUs · {selected.reduce((n,p)=>n+(copies[p.id]??0),0)} labels · quantities prefilled from current stock</DialogDescription>
      <div className="barcode-sticker-settings grid gap-3 sm:grid-cols-3"><label className="text-sm">Label format<select aria-label="Label format" className="mt-1 h-11 w-full rounded-md border bg-card px-2" value={format} onChange={e=>{setFormat(e.target.value as LabelFormat);setStart(1);}}>{Object.entries(labelFormats).map(([key,v])=><option key={key} value={key}>{v.name}</option>)}</select></label>
        <label className="text-sm">Starting slot<Input aria-label="Starting label slot" type="number" min="1" max={f.columns*f.rows} disabled={f.rows===1} value={start} onChange={e=>setStart(Number(e.target.value))}/></label>
        </div>
      <p className="barcode-sticker-print-note rounded-md border bg-muted/40 px-3 py-2 text-xs text-muted-foreground">For accurate sticker alignment, print on A4 paper in portrait orientation at <strong>Actual size / 100%</strong>. Disable “Fit”, “Shrink” or “Scale to page” in the PDF print dialog.</p>
      <Input aria-label="Search label products" placeholder="Search product / SKU / model code" value={search} onChange={e=>setSearch(e.target.value)}/>
      <div className="barcode-sticker-selection-toolbar flex flex-wrap items-center justify-between gap-2"><p className="text-xs text-muted-foreground">{filteredProducts.length} products shown</p><div className="flex gap-2"><Button type="button" size="sm" variant="outline" disabled={!filteredProducts.length} onClick={selectVisible}>Select all</Button><Button type="button" size="sm" variant="ghost" disabled={!filteredProducts.some(p=>(copies[p.id]??0)>0)} onClick={unselectVisible}>Unselect all</Button></div></div>
      <div className="barcode-sticker-product-list max-h-56 divide-y overflow-y-auto border-y">{filteredProducts.map(p=><div key={p.id} className="barcode-sticker-product-row flex items-center gap-3 py-3"><label className="flex min-w-0 flex-1 items-center gap-3 text-sm"><input type="checkbox" checked={(copies[p.id]??0)>0} onChange={e=>setCopies({...copies,[p.id]:e.target.checked?Math.max(1,defaultLabelCopies(p.stock)):0})}/><span className="break-words">{p.name}<span className="block text-xs text-muted-foreground">{p.sku}</span></span></label><Input aria-label={`Label copies ${p.sku}`} className="w-20 shrink-0" type="number" min="0" max="2000" value={copies[p.id]??defaultLabelCopies(p.stock)} onChange={e=>setCopies({...copies,[p.id]:Number(e.target.value)})}/></div>)}</div>
      {(validation||invalid||error)&&<p role="alert" className="text-sm text-destructive">{validation||error||(invalid?'One selected SKU/barcode contains characters that Code 128 cannot encode.':'')}</p>}
      <div className="barcode-sticker-print-footer flex flex-wrap items-center justify-between gap-3"><p className="text-sm text-muted-foreground">{pages.length} {f.rows===1?'stickers':'A4 sheets'} · {f.width} × {f.height} mm</p><Button disabled={!pages.length||!!validation||invalid||printing} onClick={handlePrint}><Printer/>{printing?'Preparing PDF…':'Print stickers'}</Button></div>
      {selected[0]&&<div aria-label="Barcode sticker preview" className="flex justify-center border-y py-4"><div className="sticker-preview"><Sticker product={selected[0]}/></div></div>}
    </DialogContent></Dialog>
  </>;
}
