import {afterEach,beforeEach,expect,it} from 'vitest';
import {cleanup,fireEvent,render,screen} from '@testing-library/react';
import {NetworkStatus} from './network-status';

beforeEach(()=>Object.defineProperty(navigator,'onLine',{value:true,configurable:true}));
afterEach(()=>cleanup());

it('announces that the browser is online without claiming server sync',()=>{
 render(<NetworkStatus/>);
 expect(screen.getByRole('status')).toHaveTextContent('Online');
 expect(screen.getByRole('status')).toHaveAttribute('aria-label','Online. Server sync may still be pending.');
});

it('updates accessibly when the browser loses and regains connectivity',()=>{
 render(<NetworkStatus/>);
 Object.defineProperty(navigator,'onLine',{value:false,configurable:true});
 fireEvent(window,new Event('offline'));
 expect(screen.getByRole('status')).toHaveTextContent('Offline');
 expect(screen.getByRole('status')).toHaveAttribute('aria-label','Offline. Changes are not being sent to the server.');
 Object.defineProperty(navigator,'onLine',{value:true,configurable:true});
 fireEvent(window,new Event('online'));
 expect(screen.getByRole('status')).toHaveTextContent('Online');
});
