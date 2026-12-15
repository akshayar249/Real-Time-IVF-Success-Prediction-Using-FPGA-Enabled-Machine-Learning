import serial
import struct
import time

SERIAL_PORT = 'COM9'  # Update to match your laptop's COM port
BAUD_RATE = 115200

def float_to_q8_8(val):
    """Converts floating-point number to signed 16-bit Q8.8 fixed-point integer."""
    q_val = int(round(val * 256.0))
    # Clamp to signed 16-bit range (-32768 to 32767)
    q_val = max(-32768, min(32767, q_val))
    # Return as 16-bit unsigned integer representation for struct packing
    return q_val & 0xFFFF

def send_feature_vector(ser, features, label=""):
    """Packs 8 float features into Q8.8 bytes and transmits over UART."""
    if len(features) != 8:
        raise ValueError("Expected exactly 8 input features.")
    
    packet = bytearray()
    for feat in features:
        q16 = float_to_q8_8(feat)
        packet.extend(struct.pack('>H', q16))  # Big-Endian 16-bit unsigned short
    
    print(f"\n---> Sending {label} Test Vector...")
    ser.write(packet)
    print(f"Sent {len(packet)} bytes: {[hex(b) for b in packet]}")

if __name__ == '__main__':
    try:
        ser = serial.Serial(SERIAL_PORT, BAUD_RATE, timeout=1)
        time.sleep(2)
        print(f"Connected to FPGA on {SERIAL_PORT}")

        # --- TEST 1: Positive Case ---
        # Expected: LED14 = ON (1), Display = 'P'
        pos_sample = [2.0, 3.5, 5.0, 1.2, 4.0, 8.5, 6.0, 3.1]
        send_feature_vector(ser, pos_sample, label="POSITIVE (P)")
        
        print("Waiting 5 seconds... Check board (LED14 ON, Display 'P')")
        time.sleep(5)

        # --- TEST 2: Strongly Negative Case ---
        # Expected: LED14 = OFF (0), Display = 'nP'
        neg_sample = [-20.0, -15.0, -30.0, -10.0, -25.0, -18.0, -40.0, -12.0]
        send_feature_vector(ser, neg_sample, label="NEGATIVE (nP)")
        
        print("Check board (LED14 OFF, Display 'nP')")
        time.sleep(2)
        ser.close()
        
    except serial.SerialException as e:
        print(f"Error opening serial port: {e}")